import AVFoundation
import CryptoKit
import Flutter
import Foundation
import XCTest
import UIKit
import MediaPipeTasksVision
import integration_test
@testable import Runner

private final class FrameRegistry: NSObject, FlutterTextureRegistry {
  var frames=0
  func register(_ texture: FlutterTexture) -> Int64 { 1 }
  func textureFrameAvailable(_ textureId: Int64) { frames += 1 }
  func unregisterTexture(_ textureId: Int64) {}
}

class RunnerTests: XCTestCase {
  func testPreparedCompiledReferenceMatchesItsVideoFrames() throws {
    let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
    let first=root.appendingPathComponent("LocalCoursePlayback/091.mp4")
    guard FileManager.default.fileExists(atPath:first.path) else { throw XCTSkip("需要隔离测试用的组合视频与动作参考") }
    let detector=try CoursePose.detector(mode:.image)
    for id in ["091","092","093","094","095","096","097"] {
      let video=root.appendingPathComponent("LocalCoursePlayback/\(id).mp4")
      let name=SHA256.hash(data:Data(id.utf8)).map { String(format:"%02x",$0) }.joined()+"-v4.json"
      let index=root.appendingPathComponent("CoursePoseReferences/"+name)
      let reference=try JSONDecoder().decode(CoursePoseReference.self,from:Data(contentsOf:index))
      XCTAssertTrue(reference.applies(to:id,url:video),id)
      let generator=AVAssetImageGenerator(asset:AVURLAsset(url:video))
      generator.appliesPreferredTrackTransform=true
      generator.maximumSize=CGSize(width:640,height:640)
      generator.requestedTimeToleranceBefore=CMTime(seconds:0.06,preferredTimescale:600)
      generator.requestedTimeToleranceAfter=generator.requestedTimeToleranceBefore
      let clips=reference.clips
      XCTAssertFalse(clips.isEmpty,id)
      var matched=0
      for fraction in [0.2,0.5,0.8] {
        let target=reference.duration*fraction
        let clip=try XCTUnwrap(clips.min { abs($0.start-target) < abs($1.start-target) },id)
        let times=(0..<3).map { clip.start + Double($0)*reference.referenceSpacing }
        var poses=[CoursePose]()
        for time in times {
          let cg=try generator.copyCGImage(at:CMTime(seconds:time,preferredTimescale:600),actualTime:nil)
          let image=try MPImage(uiImage:UIImage(cgImage:cg))
          let result=try detector.detect(image:image)
          guard result.landmarks.count==1,let landmarks=result.landmarks.first,
                let pose=CoursePose(landmarks:landmarks,aspect:Double(cg.width)/Double(cg.height)) else { break }
          poses.append(pose)
        }
        let result=reference.score(poses,atTimes:times)
        if id == "097" && fraction == 0.8 {
          XCTAssertNil(result,"已知参考侧别突变处不能给出错误分数")
        }
        if let result {
          matched += 1
          print("参考抽查 \(id) \(fraction) 匹配分数 \(result.score) 部位 \(result.parts)")
          XCTAssertGreaterThan(result.score,70,"\(id) at \(target)")
        } else {
          print("参考抽查 \(id) \(fraction) 无有效匹配")
        }
      }
      XCTAssertGreaterThan(matched,0,"\(id) 无有效匹配样本")
    }
  }
  func testImportedReferenceAcceptsSubmillisecondTimestampRounding() throws {
    let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data([1,2,3]).write(to:url)
    defer { try? FileManager.default.removeItem(at:url) }
    let attrs=try url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
    let modified=try XCTUnwrap(attrs.contentModificationDate).timeIntervalSince1970
    let rounded=CoursePoseReference(id:"091",bytes:3,modified:modified+0.0005,version:4,duration:1,clips:[])
    let changed=CoursePoseReference(id:"091",bytes:3,modified:modified+0.01,version:4,duration:1,clips:[])
    XCTAssertTrue(rounded.applies(to:"091",url:url))
    XCTAssertFalse(changed.applies(to:"091",url:url))
    XCTAssertFalse(rounded.applies(to:"092",url:url))
  }
  func testCompiledCoursePlaybackAdvances() throws {
    let url=FileManager.default.temporaryDirectory.appendingPathComponent("course-pose-test.mp4")
    guard FileManager.default.fileExists(atPath:url.path) else { throw XCTSkip("需要本机练习视频片段") }
    let player=AVPlayer(url:url)
    let advanced=expectation(description:"练习视频播放进度向前")
    let observer=player.addPeriodicTimeObserver(forInterval:CMTime(seconds:0.2,preferredTimescale:600),queue:.main) { time in
      if time.seconds > 0.5 { advanced.fulfill() }
    }
    defer { player.pause(); player.removeTimeObserver(observer) }
    player.play()
    wait(for:[advanced],timeout:15)
  }

  func testTwoPersonCoursesCannotBeScoringReferences() {
    let library=CoursePoseLibrary()
    for id in ["079","082","083"] {
      let done=expectation(description:"excluded \(id)")
      library.analyze(id:id,path:"unused") { result in
        XCTAssertEqual(result["status"] as? String,"unavailable")
        library.select(id:id,path:"unused",cameraQueue:DispatchQueue(label:"exclude-\(id)"),apply:{_ in}) { result in
          XCTAssertEqual(result["status"] as? String,"unavailable")
          done.fulfill()
        }
      }
      wait(for:[done],timeout:5)
    }
  }

  func testFitnessMergeBackupRestoresAndMemoryFileKeepsPreviousRevision() throws {
    let folder=FileManager.default.temporaryDirectory.appendingPathComponent("fitness-store-"+UUID().uuidString)
    defer {try? FileManager.default.removeItem(at:folder)}
    let store=try LocalStore(directoryURL:folder)
    try store.save(mode:"healthkit",payload:["goal":450,"sessions":[["id":"fixture-original"]]])
    try store.prepareRecordImport()
    let backup=try XCTUnwrap(FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil).first {$0.lastPathComponent.hasPrefix("before-record-merge-")})
    try store.save(mode:"healthkit",payload:["goal":480])
    let restoredFolder=folder.appendingPathComponent("restored")
    try FileManager.default.createDirectory(at:restoredFolder,withIntermediateDirectories:true)
    try FileManager.default.copyItem(at:backup,to:restoredFolder.appendingPathComponent("state.sqlite3"))
    let restored=try LocalStore(directoryURL:restoredFolder)
    XCTAssertEqual(try restored.load(mode:"healthkit")?["goal"] as? Int,450)
    XCTAssertEqual((try restored.load(mode:"healthkit")?["sessions"] as? [[String:String]])?.first?["id"],"fixture-original")
    try store.writePersonalMemory("# 我的AI档案\n第一版")
    try store.writePersonalMemory("# 我的AI档案\n第二版")
    XCTAssertTrue(try String(contentsOf:folder.appendingPathComponent("我的AI档案.md"),encoding:.utf8).contains("第二版"))
    XCTAssertTrue(try String(contentsOf:folder.appendingPathComponent("我的AI档案.previous.md"),encoding:.utf8).contains("第一版"))
    try store.clearAll()
    XCTAssertFalse(FileManager.default.fileExists(atPath:backup.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath:folder.appendingPathComponent("我的AI档案.md").path))
  }

  func testClosingCourseLibraryDoesNotPauseTrainingVideo() throws {
    let fixture=FileManager.default.temporaryDirectory.appendingPathComponent("course-pose-test.mp4")
    guard FileManager.default.fileExists(atPath:fixture.path) else { throw XCTSkip("需要本机课程短片") }
    let app=try XCTUnwrap(UIApplication.shared.delegate as? AppDelegate)
    let player=app.trainingPlayer
    player.replaceCurrentItem(with:AVPlayerItem(url:fixture));player.play()
    RunLoop.current.run(until:Date().addingTimeInterval(2))
    let before=player.currentTime().seconds
    app.cancelCoursePlayback()
    RunLoop.current.run(until:Date().addingTimeInterval(1))
    XCTAssertGreaterThan(player.currentTime().seconds,before+0.5)
    player.pause();player.replaceCurrentItem(with:nil)
  }

  func testLegacyReferenceIsReusedWithoutReanalysis() throws {
    let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:directory) }
    let video=directory.appendingPathComponent("original.mp4")
    try Data([1,2,3]).write(to:video)
    let attrs=try video.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
    let id="legacy", name=SHA256.hash(data:Data(id.utf8)).map { String(format:"%02x",$0) }.joined()
    let legacy=CoursePoseReference(id:id,bytes:attrs.fileSize!,modified:attrs.contentModificationDate!.timeIntervalSince1970,version:2,duration:4,clips:[])
    try JSONEncoder().encode(legacy).write(to:directory.appendingPathComponent("\(name).json"))
    let library=CoursePoseLibrary(storageDirectory:directory)
    let done=expectation(description:"reuse existing analysis")
    var selectedVersion: Int?
    library.analyze(id:id,path:video.path) { result in
      XCTAssertEqual(result["status"] as? String,"ok")
      XCTAssertFalse(FileManager.default.fileExists(atPath:directory.appendingPathComponent("\(name)-v3.json").path))
      library.select(id:id,path:video.path,cameraQueue:DispatchQueue(label:"legacy-select"),apply:{ reference in
        if let reference { selectedVersion=reference.version }
      }) { result in
        XCTAssertEqual(result["status"] as? String,"ok")
        XCTAssertEqual(selectedVersion,2)
        done.fulfill()
      }
    }
    wait(for:[done],timeout:5)
  }

  func testCourseVideoPublishesNewFramesAfterPreparingPaused() throws {
    let fixture=FileManager.default.temporaryDirectory.appendingPathComponent("course-pose-test.mp4")
    guard FileManager.default.fileExists(atPath:fixture.path) else { throw XCTSkip("需要本机课程短片") }
    let player=AVPlayer(), registry=FrameRegistry(), video=CourseVideoFrames(player:player,registry:registry)
    video.load(fixture)
    RunLoop.current.run(until:Date().addingTimeInterval(2))
    let before=registry.frames
    player.play()
    RunLoop.current.run(until:Date().addingTimeInterval(3))
    player.pause();video.pause()
    XCTAssertGreaterThan(player.currentTime().seconds,1)
    XCTAssertGreaterThan(registry.frames,before+2,"准备阶段显示首帧后仍应持续更新播放画面")
  }

  func testLegacyAnalyzedCourseRemainsVisibleWithoutDuplicatingNewIndex() throws {
    let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    defer { try? FileManager.default.removeItem(at:directory) }
    let id="legacy-course", name=SHA256.hash(data:Data(id.utf8)).map { String(format:"%02x",$0) }.joined()
    for version in [2,3] {
      let reference=CoursePoseReference(id:id,bytes:0,modified:0,version:version,duration:1,clips:[])
      let filename=version == 2 ? "\(name).json" : "\(name)-v3.json"
      try JSONEncoder().encode(reference).write(to:directory.appendingPathComponent(filename))
    }
    let done=expectation(description:"legacy reference remains listed")
    CoursePoseLibrary(storageDirectory:directory).list { result in
      XCTAssertEqual((result["data"] as? [String:Any])?["ids"] as? [String],[id])
      done.fulfill()
    }
    wait(for:[done],timeout:5)
  }

  func testMatchUsesCurrentVideoTimeAndDoesNotBorrowOtherClips() throws {
    func pose(_ angle: Double) throws -> CoursePose {
      try JSONDecoder().decode(CoursePose.self, from: JSONEncoder().encode(["directions":Array(repeating:angle,count:12)]))
    }
    let first=Array(repeating:try pose(0),count:3)
    let second=Array(repeating:try pose(.pi/2),count:3)
    let ref=CoursePoseReference(id:"test",bytes:0,modified:0,version:3,duration:12,
      clips:[.init(start:0,poses:first),.init(start:10,poses:second)])
    XCTAssertEqual(ref.score(first,at:0.9)?.score,100)
    XCTAssertEqual(ref.score(first,at:10.9)?.score,0)
    XCTAssertNil(ref.score(first,at:5))
    XCTAssertNil(ref.score(first,at:.nan))
    XCTAssertEqual(ref.score([first[0],second[0],second[0]],atTimes:[0.9,10.9,10.9])?.score,100)
    XCTAssertNil(ref.score(first,atTimes:[0.9,5,10.9]))
    let dense=CoursePoseReference(id:"dense",bytes:0,modified:0,version:4,duration:2,
      clips:[.init(start:0,poses:first)])
    XCTAssertEqual(dense.score(first,atTimes:[0.45,0.45,0.45])?.score,100)
    XCTAssertNil(dense.score(first,atTimes:[1.5,1.5,1.5]))
  }

  func testAbruptReferenceSideFlipIsNotScored() throws {
    func pose(_ flipped: Bool) throws -> CoursePose {
      var angles=Array(repeating:0.0,count:12)
      if flipped { angles[6] = .pi; angles[7] = .pi }
      return try JSONDecoder().decode(CoursePose.self,from:JSONEncoder().encode(["directions":angles]))
    }
    let normal=try pose(false), flipped=try pose(true)
    let reference=CoursePoseReference(id:"test",bytes:0,modified:0,version:4,duration:2,
      clips:[.init(start:0,poses:[normal,normal,normal]),
             .init(start:0.225,poses:[normal,normal,flipped]),
             .init(start:0.45,poses:[normal,flipped,flipped])])
    XCTAssertNil(reference.score([normal,normal,normal],atTimes:[0.45,0.675,0.9]))
  }

  func testReferenceFlipBetweenCameraSamplesIsNotScored() throws {
    func pose(_ flipped: Bool) throws -> CoursePose {
      var angles=Array(repeating:0.0,count:12)
      if flipped { angles[6] = .pi; angles[7] = .pi }
      return try JSONDecoder().decode(CoursePose.self,from:JSONEncoder().encode(["directions":angles]))
    }
    let normal=try pose(false), flipped=try pose(true)
    let reference=CoursePoseReference(id:"test",bytes:0,modified:0,version:4,duration:2,
      clips:[.init(start:0,poses:[normal,normal,normal]),
             .init(start:0.225,poses:[normal,normal,flipped]),
             .init(start:0.45,poses:[normal,flipped,normal]),
             .init(start:0.675,poses:[flipped,normal,normal]),
             .init(start:0.9,poses:[normal,normal,normal])])
    XCTAssertNil(reference.score([normal,normal,normal],atTimes:[0.45,0.9,1.35]))
  }

  func testPhoneCameraControlsIntegration() throws {
    let plugin=IntegrationTestPlugin.instance()
    let deadline=Date().addingTimeInterval(90)
    while plugin.testResults == nil && Date() < deadline {
      RunLoop.current.run(until:Date().addingTimeInterval(0.1))
    }
    let results=try XCTUnwrap(plugin.testResults,"真机集成测试未返回结果")
    let name="real iPhone camera, local video and training controls"
    XCTAssertEqual(results[name],"success",results[name] ?? "未运行指定的相机跟练测试")
  }

  func testCancelledAnalysisDoesNotPublishCourse() throws {
    let library = CoursePoseLibrary()
    let id = UUID().uuidString
    let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("course-pose-test.mp4")
    guard FileManager.default.fileExists(atPath:fixture.path) else {
      throw XCTSkip("本测试需要专用课程片段")
    }
    let completion = expectation(description:"取消后不发布参考")
    library.analyze(id:id,path:fixture.path) { response in
      XCTAssertEqual(response["status"] as? String, "cancelled")
      library.list { response in
        let data = response["data"] as? [String:Any]
        XCTAssertFalse((data?["ids"] as? [String] ?? []).contains(id))
        completion.fulfill()
      }
    }
    library.cancel(id:id)
    wait(for:[completion],timeout:30)
  }

  func testMediaPipeMatchesLocalCourseFrames() throws {
    let local = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
      .appendingPathComponent("LocalCourses/015.mp4")
    let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("course-pose-test.mp4")
    let url = FileManager.default.fileExists(atPath:fixture.path) ? fixture : local
    guard FileManager.default.fileExists(atPath:url.path) else {
      throw XCTSkip("需要本机课程视频 015.mp4 或 tmp/course-pose-test.mp4")
    }
    let reference: CoursePoseReference
    do {
      reference = try CoursePoseReference.extract(id:"verification",url:url,cancelled:{false})
    } catch {
      let debug = try diagnostic(for:url)
      XCTFail("影片参考分析失败：\(error)，\(debug)")
      return
    }
    let poses = try XCTUnwrap(reference.clips.first { reference.score($0.poses)?.parts.count == 3 }?.poses)
    XCTAssertNil(reference.score(Array(poses.prefix(2))))
    let result = try XCTUnwrap(reference.score(poses))
    XCTAssertEqual(result.score,100)
    XCTAssertEqual(result.parts,["arms":100,"torso":100,"legs":100])
    // Feed actual decoded BGRA buffers through the same timed detector as the
    // camera delegate; the test requires no camera or personal recording.
    let clip = try XCTUnwrap(reference.clips.first { reference.score($0.poses)?.parts.count == 3 })
    XCTAssertEqual(reference.score(clip.poses,at:clip.start + 2*reference.referenceSpacing)?.score,100)
    XCTAssertNil(reference.score(clip.poses,at:reference.duration + 5))
    let reader = try AVAssetReader(asset:AVURLAsset(url:url))
    let track = try XCTUnwrap(reader.asset.tracks(withMediaType:.video).first)
    let output = AVAssetReaderTrackOutput(track:track,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
    reader.add(output)
    reader.timeRange=CMTimeRange(start:CMTime(seconds:clip.start,preferredTimescale:600),duration:CMTime(seconds:1.8,preferredTimescale:600))
    XCTAssertTrue(reader.startReading())
    defer { reader.cancelReading() }
    let videoDetector = try CoursePose.detector(mode:.video)
    var input=[CoursePose](), next=clip.start
    while input.count < 3, let sample=output.copyNextSampleBuffer() {
      let t=CMSampleBufferGetPresentationTimeStamp(sample).seconds
      guard t+0.022 >= next, let pixels=CMSampleBufferGetImageBuffer(sample) else { continue }
      next=t+CoursePoseReference.spacing
      if let p=try CoursePose.videoFrame(pixels,timestamp:Int(t*1000),detector:videoDetector) { input.append(p) }
    }
    let timedResult = try XCTUnwrap(reference.score(input))
    XCTAssertGreaterThan(timedResult.score,70)
    let isolated = CoursePoseReference(id:"test",bytes:0,modified:0,version:1,
      duration:2,clips:[CoursePoseReference.Clip(start:0,poses:poses)])
    let raisedArms = try poses.map { pose in
      var angles = pose.directions
      for i in 0..<4 { angles[i] = angles[i].map { $0 + .pi/2 } }
      let data = try JSONEncoder().encode(["directions":angles])
      return try JSONDecoder().decode(CoursePose.self,from:data)
    }
    let changed = try XCTUnwrap(isolated.score(raisedArms))
    XCTAssertLessThan(changed.score,result.score)
    XCTAssertLessThan(try XCTUnwrap(changed.parts["arms"]),50)
    XCTAssertEqual(changed.parts["legs"],100)
    let hiddenArms = try poses.map { pose in
      var angles = pose.directions
      for i in 0..<4 { angles[i] = nil }
      return try JSONDecoder().decode(CoursePose.self,from:JSONEncoder().encode(["directions":angles]))
    }
    let partial = try XCTUnwrap(isolated.score(hiddenArms))
    XCTAssertNil(partial.parts["arms"])
    XCTAssertEqual(partial.parts["torso"],100)
    let hiddenLegs = try poses.map { pose in
      var angles = pose.directions
      for i in 8..<12 { angles[i] = nil }
      return try JSONDecoder().decode(CoursePose.self,from:JSONEncoder().encode(["directions":angles]))
    }
    XCTAssertNil(isolated.score(hiddenLegs))
    let emptyFrame = UIGraphicsImageRenderer(size:CGSize(width:240,height:320)).image { ctx in
      UIColor.black.setFill()
      ctx.fill(CGRect(x:0,y:0,width:240,height:320))
    }
    let detector = try CoursePose.detector(mode:.image)
    let empty = try detector.detect(image:MPImage(uiImage:emptyFrame))
    XCTAssertTrue(empty.landmarks.isEmpty)
    XCTAssertNil(CoursePose(landmarks:[],aspect:0.75))
  }

  func testAnalyzedReferenceRestoresAndRejectsReplacedVideo() throws {
    let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("course-pose-test.mp4")
    guard FileManager.default.fileExists(atPath:fixture.path) else { throw XCTSkip("本测试需要专用课程片段") }
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
    defer { try? FileManager.default.removeItem(at:directory) }
    let library = CoursePoseLibrary(storageDirectory:directory)
    let finished=expectation(description:"持久化后可再次选中")
    let queue=DispatchQueue(label:"app.taiji.reference-test")
    library.analyze(id:"test",path:fixture.path) { response in
      XCTAssertEqual(response["status"] as? String,"ok")
      let restored=CoursePoseLibrary(storageDirectory:directory)
      restored.list { response in
        let data=response["data"] as? [String:Any]
        XCTAssertEqual(data?["ids"] as? [String],["test"])
        restored.select(id:"test",path:fixture.path,cameraQueue:queue,apply:{ _ in }) { response in
          XCTAssertEqual(response["status"] as? String,"ok")
          restored.select(id:"test",path:fixture.deletingLastPathComponent().appendingPathComponent("missing.mp4").path,
             cameraQueue:queue,apply:{ value in XCTAssertNil(value) }) { response in
            XCTAssertEqual(response["status"] as? String,"unavailable")
            finished.fulfill()
          }
        }
      }
    }
    wait(for:[finished],timeout:30)
  }

  func testCompleteOfflineLessonHasReferenceClips() throws {
    let url = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
      .appendingPathComponent("LocalCourses/015.mp4")
    guard FileManager.default.fileExists(atPath:url.path) else {
      throw XCTSkip("本测试需要专用模拟器中的 015.mp4")
    }
    let reference = try CoursePoseReference.extract(id:"course-015",url:url,cancelled:{false})
    XCTAssertGreaterThan(reference.duration,360)
    XCTAssertGreaterThan(reference.clips.count,1)
    let times = reference.clips.map(\.start)
    XCTAssertGreaterThan((times.max() ?? 0) - (times.min() ?? 0), reference.duration * 0.5)
    print("COURSE_REFERENCE_VERIFIED clips=\(reference.clips.count), frames=\(reference.frameCount), seconds=\(Int(reference.duration))")
  }

  private func diagnostic(for url:URL) throws -> String {
    let asset=AVURLAsset(url:url)
    let generator=AVAssetImageGenerator(asset:asset)
    generator.appliesPreferredTrackTransform=true
    generator.maximumSize=CGSize(width:640,height:640)
    generator.requestedTimeToleranceBefore=CMTime(seconds:0.06,preferredTimescale:600)
    generator.requestedTimeToleranceAfter=generator.requestedTimeToleranceBefore
    let detector=try CoursePose.detector(mode:.image)
    var samples = [String]()
    for t in [0.3,1.4,3.0,5.0] where t < asset.duration.seconds {
      do {
        let cg=try generator.copyCGImage(at:CMTime(seconds:t,preferredTimescale:600), actualTime:nil)
        let image=try MPImage(uiImage:UIImage(cgImage:cg))
        let result=try detector.detect(image:image)
        var details=["t=\(t)", "pixels=\(cg.width)x\(cg.height)", "people=\(result.landmarks.count)"]
        if let person=result.landmarks.first {
          for i in [11,12,13,14,15,16,23,24,25,26,27,28] where !CoursePose.usable(person[i]) {
            let pt=person[i]
            details.append("j\(i),v=\(pt.visibility?.floatValue ?? -1),p=\(pt.presence?.floatValue ?? -1),inside=\(pt.x>0 && pt.x<1 && pt.y>0 && pt.y<1)")
          }
        }
        samples.append(details.joined(separator:" "))
      } catch { samples.append("decode/pose \(error)") }
    }
    return samples.joined(separator:"; ")
  }
}
