import AVFoundation
import CryptoKit
import MediaPipeTasksVision
import UIKit

// Keypoints are used in memory. Only segment directions from the selected
// teaching video are cached, never camera images or live landmark histories.
struct CoursePose: Codable {
  let directions: [Double?]

  init?(landmarks: [NormalizedLandmark], aspect: Double) {
    let pairs = [(11,13), (13,15), (12,14), (14,16), (23,11), (24,12), (11,12), (23,24),
                 (23,25), (25,27), (24,26), (26,28)]
    guard landmarks.count > 28, aspect > 0 else { return nil }
    var angles = [Double?]()
    for (a,b) in pairs {
      let p = landmarks[a], q = landmarks[b]
      guard Self.usable(p), Self.usable(q) else { angles.append(nil); continue }
      let dx = Double(q.x - p.x) * aspect, dy = Double(q.y - p.y)
      guard hypot(dx,dy) > 0.012 else { angles.append(nil); continue }
      angles.append(atan2(dy,dx))
    }
    // Loose sleeves often hide a wrist even when elbows, trunk and legs are
    // clear. Keep measurable segments; a cropped lower body cannot qualify.
    guard angles[4..<8].compactMap({$0}).count >= 2,
          angles[8..<10].contains(where:{$0 != nil}), angles[10..<12].contains(where:{$0 != nil}) else { return nil }
    directions = angles
  }

  static func usable(_ p: NormalizedLandmark) -> Bool {
    (p.visibility?.doubleValue ?? 0) >= 0.55 && (p.presence?.doubleValue ?? 0) >= 0.55 &&
      p.x > 0.015 && p.x < 0.985 && p.y > 0.015 && p.y < 0.985
  }

  static func videoFrame(_ pixels: CVPixelBuffer, timestamp: Int, detector: PoseLandmarker) throws -> Self? {
    let results = try detector.detect(videoFrame: MPImage(pixelBuffer:pixels), timestampInMilliseconds:timestamp)
    guard results.landmarks.count == 1, let landmarks=results.landmarks.first else { return nil }
    let aspect = Double(CVPixelBufferGetWidth(pixels)) / Double(CVPixelBufferGetHeight(pixels))
    return Self(landmarks:landmarks,aspect:aspect)
  }

  static func detector(mode: RunningMode) throws -> PoseLandmarker {
    guard let model = Bundle.main.path(forResource: "pose_landmarker_lite", ofType: "task") else {
      throw CoursePoseError.model
    }
    let options = PoseLandmarkerOptions()
    options.baseOptions.modelAssetPath = model
    options.baseOptions.delegate = .CPU
    options.runningMode = mode
    options.numPoses = 2
    return try PoseLandmarker(options: options)
  }
}

enum CoursePoseError: Error { case model, noReference, cancelled }

struct CoursePoseReference: Codable {
  static let version = 4
  static let spacing = 0.45
  static let denseSpacing = 0.225
  struct Clip: Codable {
    let start: Double
    let poses: [CoursePose]
  }
  let id: String
  let bytes: Int
  let modified: TimeInterval
  let version: Int
  let duration: Double
  let clips: [Clip]
  var referenceSpacing: Double { version >= 4 ? Self.denseSpacing : Self.spacing }
  var frameCount: Int { clips.reduce(0) { $0 + $1.poses.count } }

  // Sample three consecutive poses per window across the entire lesson. A
  // cutaway, occluded student or second person invalidates that whole window.
  static func extract(id: String, url: URL, cancelled: () -> Bool) throws -> Self {
    let attrs = try url.resourceValues(forKeys: [.fileSizeKey,.contentModificationDateKey])
    let asset = AVURLAsset(url: url)
    let duration = asset.duration.seconds
    guard duration.isFinite, duration > denseSpacing * 2 else { throw CoursePoseError.noReference }
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 640, height: 640)
    generator.requestedTimeToleranceAfter = CMTime(seconds: 0.06, preferredTimescale: 600)
    generator.requestedTimeToleranceBefore = generator.requestedTimeToleranceAfter
    let detector = try CoursePose.detector(mode: .image)
    var clips = [Clip]()
    var poses = [CoursePose]()
    for index in 0...Int(duration / denseSpacing) {
        if cancelled() { throw CoursePoseError.cancelled }
        let time = Double(index)*denseSpacing
        if time >= duration { break }
        let pose: CoursePose? = try autoreleasepool {
          guard let cg = try? generator.copyCGImage(at: CMTime(seconds: time,preferredTimescale: 600), actualTime:nil) else { return nil }
          let image = try MPImage(uiImage: UIImage(cgImage: cg))
          let results = try detector.detect(image: image)
          guard results.landmarks.count == 1, let landmarks = results.landmarks.first else { return nil }
          return CoursePose(landmarks: landmarks,aspect: Double(cg.width)/Double(cg.height))
        }
        guard let pose else { poses.removeAll(keepingCapacity:true); continue }
        poses.append(pose)
        if poses.count > 3 { poses.removeFirst() }
        if poses.count == 3 { clips.append(Clip(start:time - 2*denseSpacing,poses:poses)) }
    }
    guard !clips.isEmpty else { throw CoursePoseError.noReference }
    return Self(id:id,bytes:attrs.fileSize ?? 0,modified:attrs.contentModificationDate?.timeIntervalSince1970 ?? 0,
                version:Self.version,duration:duration,clips:clips)
  }

  func applies(to id: String, url: URL) -> Bool {
    guard self.id == id, (2...Self.version).contains(version),
          let attrs = try? url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey]) else { return false }
    guard let actualModified=attrs.contentModificationDate?.timeIntervalSince1970 else { return false }
    return bytes == attrs.fileSize && abs(modified - actualModified) < 0.001
  }

  func score(_ live: [CoursePose], at videoTime: Double? = nil) -> (score: Int, parts: [String:Int])? {
    guard live.count == 3 else { return nil }
    let candidates: [Clip]
    if let videoTime {
      guard videoTime.isFinite,
            let clip = clips.min(by:{ abs($0.start + 2*referenceSpacing - videoTime) < abs($1.start + 2*referenceSpacing - videoTime) }),
            abs(clip.start + 2*referenceSpacing - videoTime) <= Self.spacing * 0.75 else { return nil }
      candidates = [clip]
    } else { candidates = clips }
    var best: (score: Int, parts: [String:Int])?
    for clip in candidates {
      var parts = [String:Int]()
      let regions = ["arms","torso","legs"]
      for region in 0..<3 {
        let base = region*4
        var segments = [(index:Int,error:Double)]()
        for k in base..<(base+4) {
          var sum = 0.0, count = 0
          for (actual,demo) in zip(live,clip.poses) {
            if let a=actual.directions[k], let b=demo.directions[k] {
              let delta=a-b
              sum += abs(atan2(sin(delta),cos(delta)))
              count += 1
            }
          }
          if count == 3 { segments.append((k-base,sum / Double(count))) }
        }
        // Bilateral regions need evidence on both sides; trunk directions
        // require at least two distinct measurements over the whole window.
        guard segments.count >= 2 else { continue }
        if region != 1 && !(segments.contains{$0.index < 2} && segments.contains{$0.index >= 2}) { continue }
        let mean = segments.reduce(0) { $0 + $1.error } / Double(segments.count)
        parts[regions[region]] = Int((100 * max(0, 1 - mean / (.pi/2))).rounded())
      }
      guard parts["torso"] != nil, parts["legs"] != nil else { continue }
      let overall = Int((Double(parts.values.reduce(0,+)) / Double(parts.count)).rounded())
      if best == nil || parts.count > best!.parts.count ||
          (parts.count == best!.parts.count && overall > best!.score) {
        best = (overall, parts)
      }
    }
    return best
  }

  func score(_ live: [CoursePose], atTimes times: [Double]) -> (score: Int, parts: [String:Int])? {
    guard live.count == 3, times.count == 3 else { return nil }
    var poses = [CoursePose]()
    var selectedStarts = [Double]()
    for time in times {
      guard time.isFinite,
            let clip=clips.min(by:{ abs($0.start + 2*referenceSpacing - time) < abs($1.start + 2*referenceSpacing - time) }),
            abs(clip.start + 2*referenceSpacing - time) <= Self.spacing * 0.75,
            let pose=clip.poses.last else { return nil }
      poses.append(pose)
      selectedStarts.append(clip.start)
    }
    // A sudden left/right swap in the reference can look like a torso error.
    let first=selectedStarts.min()!,last=selectedStarts.max()!
    let referencePoses=clips.filter { $0.start >= first && $0.start <= last }
      .sorted { $0.start < $1.start }.compactMap { $0.poses.last }
    for (earlier,later) in zip(referencePoses,referencePoses.dropFirst()) {
      for index in [6,7] {
        if let a=earlier.directions[index],let b=later.directions[index],
           abs(atan2(sin(a-b),cos(a-b))) > .pi/2 { return nil }
      }
    }
    let aligned=Self(id:id,bytes:bytes,modified:modified,version:version,duration:duration,clips:[Clip(start:0,poses:poses)])
    return aligned.score(live)
  }
}

final class CoursePoseLibrary {
  private static let excludedCourses: Set<String> = ["079", "082", "083"]
  private let work = DispatchQueue(label:"app.taiji.reference-analysis",qos:.userInitiated)
  private let lock = NSLock()
  private var jobs: [String:UUID] = [:]
  private var epoch = 0
  private let storageDirectory: URL?

  init(storageDirectory: URL? = nil) { self.storageDirectory = storageDirectory }

  private func directory() throws -> URL {
    var directory = try storageDirectory ?? FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
      .appendingPathComponent("CoursePoseReferences",isDirectory:true)
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    var attributes = URLResourceValues()
    attributes.isExcludedFromBackup = true
    try directory.setResourceValues(attributes)
    return directory
  }

  private func file(_ id: String, version: Int? = CoursePoseReference.version) throws -> URL {
    let name = SHA256.hash(data:Data(id.utf8)).map { String(format:"%02x",$0) }.joined()
    let filename = version.map { "\(name)-v\($0)" } ?? name
    return try directory().appendingPathComponent(filename).appendingPathExtension("json")
  }

  private func read(id: String, path: String) -> CoursePoseReference? {
    for version in [CoursePoseReference.version,3,nil] {
      guard let url=try? file(id,version:version),let data=try? Data(contentsOf:url),
            let reference=try? JSONDecoder().decode(CoursePoseReference.self,from:data),
            reference.applies(to:id,url:URL(fileURLWithPath:path)) else { continue }
      return reference
    }
    return nil
  }

  func analyze(id:String, path:String, completion:@escaping ([String:Any])->Void) {
    guard !Self.excludedCourses.contains(id) else {
      completion(reply("unavailable","这节课有双人示范，可正常播放，但不作为动作评分参考。"));return
    }
    let token=UUID()
    lock.lock(); jobs[id]=token; lock.unlock()
    work.async {
      func active() -> Bool { self.lock.lock(); defer { self.lock.unlock() }; return self.jobs[id] == token }
      let response: [String:Any]
      do {
        guard active() else { throw CoursePoseError.cancelled }
        let reference: CoursePoseReference
        if let cached = self.read(id:id,path:path) { reference=cached }
        else {
          reference = try CoursePoseReference.extract(id:id,url:URL(fileURLWithPath:path),cancelled:{ !active() })
          let data=try JSONEncoder().encode(reference), dest=try self.file(id)
          self.lock.lock()
          defer { self.lock.unlock() }
          guard self.jobs[id] == token else { throw CoursePoseError.cancelled }
          try data.write(to:dest,options:.atomic)
        }
        response=reply("ok","课程动作分析完成",["frames":reference.frameCount,"duration":reference.duration])
      } catch CoursePoseError.cancelled { response=reply("cancelled","已取消分析") }
      catch CoursePoseError.noReference { response=reply("unavailable","没有找到可连续比对的单人全身示范") }
      catch { response=reply("unavailable","视频动作分析暂不可用") }
      self.lock.lock(); if self.jobs[id] == token { self.jobs.removeValue(forKey:id) }; self.lock.unlock()
      DispatchQueue.main.async { completion(response) }
    }
  }

  func cancel(id:String) { lock.lock(); jobs.removeValue(forKey:id); lock.unlock() }

  // Selection uses a separate queue from expensive analysis. Its generation is
  // checked when it reaches the camera queue, including a rapid leave/re-enter.
  func select(id:String?, path:String?, cameraQueue:DispatchQueue,
              apply:@escaping (CoursePoseReference?)->Void, completion:@escaping ([String:Any])->Void) {
    if let id, Self.excludedCourses.contains(id) {
      select(id:nil,path:nil,cameraQueue:cameraQueue,apply:apply) { _ in
        completion(reply("unavailable","这节课有双人示范，可正常播放，但不作为动作评分参考。"))
      }
      return
    }
    lock.lock(); epoch += 1; let selected=epoch; lock.unlock()
    cameraQueue.async { apply(nil) }
    DispatchQueue.global(qos:.userInitiated).async {
      let reference = id.flatMap { key in path.flatMap { self.read(id:key,path:$0) } }
      cameraQueue.async {
        self.lock.lock(); let current = self.epoch == selected; self.lock.unlock()
        if current { apply(reference) }
        let result = !current ? reply("cancelled","课程已切换") : id == nil || reference != nil ?
          reply("ok","跟练参照已切换") : reply("unavailable","请先分析课程视频")
        DispatchQueue.main.async { completion(result) }
      }
    }
  }

  func list(completion:@escaping ([String:Any])->Void) {
    DispatchQueue.global(qos:.utility).async {
      var ids = Set<String>()
      if let dir = try? self.directory(),
         let files = try? FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil) {
        for file in files where file.pathExtension == "json" {
          guard let data=try? Data(contentsOf:file), let ref=try? JSONDecoder().decode(CoursePoseReference.self,from:data),
                (2...CoursePoseReference.version).contains(ref.version) else { continue }
          if !Self.excludedCourses.contains(ref.id) { ids.insert(ref.id) }
        }
      }
      let result=reply("ok","已分析课程",["ids":ids.sorted()])
      DispatchQueue.main.async { completion(result) }
    }
  }
}
