import AVFoundation
import CoreImage
import MediaPipeTasksVision
import Vision
import Flutter
import UIKit

final class CameraService: NSObject, FlutterStreamHandler, AVCaptureVideoDataOutputSampleBufferDelegate {
  let session = AVCaptureSession()
  private var previewFrames: PixelBufferTexture?
  var textureID: Int64 { previewFrames?.id ?? -1 }
  var previewHasFrame: Bool {previewFrames?.hasFrame ?? false}
  func registerPreview(_ registry: FlutterTextureRegistry) { previewFrames=PixelBufferTexture(registry) }
  private let queue = DispatchQueue(label:"app.taiji.camera", qos:.userInitiated)
  private var sink: FlutterEventSink?
  private var generation = 0, sequence = 0
  private var sessionID: String?, segmentID: String?, configured = false
  private var counter = PoseCycleCounter()
  private var totalFrames = 0, validFrames = 0
  private var lastFrame = -1.0, lastEvent = -1.0
  private var latest: [String:Any] = [:]
  private var currentPhase = "unavailable"
  private let referenceLibrary = CoursePoseLibrary()
  private var reference: CoursePoseReference?
  private var matcher: PoseLandmarker?
  private var liveWindow = [CoursePose]()
  private var liveVideoTimes = [Double]()
  private var lastMatchTime: Double?
  private var lastVideoTime: Double?
  private var match: (score: Int, parts: [String:Int])?
  private var matchReason = "warming"
  var coursePlaybackTime: (() -> Double?)?
  private var frameAspect = 0.75

  func analyzeReference(id:String,path:String,completion:@escaping ([String:Any])->Void) {
    referenceLibrary.analyze(id:id,path:path,completion:completion)
  }
  func cancelAnalysis(id:String) { referenceLibrary.cancel(id:id) }
  func listAnalyzed(completion:@escaping ([String:Any])->Void) { referenceLibrary.list(completion:completion) }
  func selectReference(id:String?,path:String?,completion:@escaping ([String:Any])->Void) {
    referenceLibrary.select(id:id,path:path,cameraQueue:queue,apply:{ reference in
      self.reference = reference
      self.matcher = nil
      self.resetMatch()
    },completion:completion)
  }
  private func resetMatch() {
    liveWindow.removeAll(keepingCapacity:true)
    liveVideoTimes.removeAll(keepingCapacity:true)
    match=nil
    matchReason="warming"
    lastMatchTime=nil
    lastVideoTime=nil
  }
  private func matchFrame(_ pixels:CVPixelBuffer,time:Double,videoTime:Double?,tracking:Bool) {
    guard tracking else { resetMatch();matchReason="person";return }
    guard let reference else { resetMatch();matchReason="reference";return }
    guard let videoTime, videoTime.isFinite else { resetMatch();matchReason="playback";return }
    if let last=lastMatchTime {
      if time <= last || time - last > 1.5 || (lastVideoTime.map { abs((videoTime - $0) - (time - last)) > 0.35 } ?? false) { resetMatch() }
      else if time - last < CoursePoseReference.spacing - 0.05 { return }
    }
    do {
      if matcher == nil { matcher=try CoursePose.detector(mode:.video) }
      guard let detector=matcher,
            let pose=try CoursePose.videoFrame(pixels,timestamp:Int(time*1000),detector:detector) else { resetMatch();matchReason="person";return }
      lastMatchTime=time
      lastVideoTime=videoTime
      liveWindow.append(pose)
      liveVideoTimes.append(videoTime)
      if liveWindow.count > 3 { liveWindow.removeFirst();liveVideoTimes.removeFirst() }
      match=reference.score(liveWindow,atTimes:liveVideoTimes)
      matchReason=liveWindow.count < 3 ? "warming" : match == nil ? "unavailable" : "ready"
    } catch { resetMatch();matchReason="unavailable" }
  }
  override init() {
    super.init()
    NotificationCenter.default.addObserver(self,selector:#selector(background),name:UIApplication.didEnterBackgroundNotification,object:nil)
    NotificationCenter.default.addObserver(self,selector:#selector(interrupted),name:AVCaptureSession.wasInterruptedNotification,object:session)
    NotificationCenter.default.addObserver(self,selector:#selector(interrupted),name:AVCaptureSession.runtimeErrorNotification,object:session)
  }
  @objc private func background() { stop { _ in } }
  @objc private func interrupted() {
    queue.async { self.generation += 1; if self.session.isRunning { self.session.stopRunning() }; self.counter.resetTracking(); self.currentPhase="unavailable"; self.resetMatch(); self.emit(status:"interrupted",points:[:]) }
  }
  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? { sink=events; return nil }
  func onCancel(withArguments arguments: Any?) -> FlutterError? { sink=nil; return nil }
  func start(id:String, completion:@escaping ([String:Any])->Void) {
    #if targetEnvironment(simulator)
    completion(reply("unavailable","iPhone模拟器不提供本App相机采集，请在手机验证。"));return
    #else
    guard AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.front) != nil else {completion(reply("unavailable","这台设备没有可用前置相机，请在iPhone验证；仍可阅读步骤。"));return}
    queue.async {
      self.generation += 1; let token=self.generation
      let begin = {
        DispatchQueue.main.async {
          guard AVCaptureDevice.authorizationStatus(for:.video) == .authorized else {completion(reply("denied","相机未获授权；可在设置中开启，或返回查看文字步骤。"));return}
          guard UIApplication.shared.applicationState == .active else {completion(reply("cancelled","App尚未回到前台。回到App后请再次点开始或继续。"));return}
          self.queue.async {
          guard token == self.generation else { DispatchQueue.main.async { completion(reply("cancelled","相机启动已取消")) }; return }
          do {
            if !self.configured { try self.configure() }
            self.resetMatch();self.matcher=nil;self.counter=PoseCycleCounter();self.totalFrames=0;self.validFrames=0;self.currentPhase="unavailable"
            let segment=UUID().uuidString;self.segmentID=segment
            self.sessionID=id;self.counter.resetTracking();self.lastFrame = -1;self.lastEvent = -1
            if !self.session.isRunning { self.session.startRunning() }
            guard self.session.isRunning else { throw NSError(domain:"Camera",code:1) }
            DispatchQueue.main.async { completion(reply("ok","相机已启动，等待单人全身入镜。",["session_id":id,"segment_id":segment,"mirrored":true])) }
          } catch { DispatchQueue.main.async { completion(reply("unavailable","相机暂不可用；未开始训练，可稍后重试或阅读文字步骤。")) } }
        }
        }
      }
      if AVCaptureDevice.authorizationStatus(for:.video) == .notDetermined {
        AVCaptureDevice.requestAccess(for:.video) { _ in begin() }
      } else { begin() }
    }
    #endif
  }
  private func configure() throws {
    guard let device=AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.front) else { throw NSError(domain:"Camera",code:2) }
    let input=try AVCaptureDeviceInput(device:device),output=AVCaptureVideoDataOutput()
    output.alwaysDiscardsLateVideoFrames=true
    output.videoSettings=[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA]
    output.setSampleBufferDelegate(self,queue:queue)
    session.beginConfiguration()
    defer { session.commitConfiguration() }
    session.sessionPreset = .vga640x480
    guard session.canAddInput(input),session.canAddOutput(output) else { throw NSError(domain:"Camera",code:3) }
    session.addInput(input);session.addOutput(output)
    if let connection=output.connection(with:.video) {
      if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle=90 }
      if connection.isVideoMirroringSupported { connection.automaticallyAdjustsVideoMirroring=false;connection.isVideoMirrored=false }
    }
    configured=true
  }
  func stop(completion:@escaping ([String:Any])->Void) {
    queue.async {
      self.generation += 1
      if self.session.isRunning { self.session.stopRunning() }
      let data=self.stats()
      self.counter.resetTracking();self.currentPhase="unavailable"
      self.resetMatch()
      DispatchQueue.main.async { completion(reply("ok","相机已停止",data)) }
    }
  }
  private func stats() -> [String:Any] {
    ["match_time":lastMatchTime as Any? ?? NSNull(),"match_video_time":lastVideoTime as Any? ?? NSNull(),"frameAspect":frameAspect,"matchScore":match?.score as Any? ?? NSNull(),"matchParts":match?.parts ?? [:],"matchReason":matchReason,"phase":currentPhase,"session_id":sessionID as Any? ?? NSNull(),"segment_id":segmentID as Any? ?? NSNull(),"valid_cycles":counter.cycles,"frames":totalFrames,"valid_frames":validFrames,"coverage":totalFrames == 0 ? NSNull() : Double(validFrames)/Double(totalFrames),"score":NSNull(),"recognition":"vision-experimental-2"]
  }
  private func emit(status:String,points:[String:Any]) {
    sequence += 1
    var event=stats();event["status"]=status;event["sequence"]=sequence;event["points"]=points;event["mirrored"]=true;event["orientation"]="portrait";event["timestamp_ms"]=Int64(Date().timeIntervalSince1970*1000)
    latest=event
    DispatchQueue.main.async { [weak self] in self?.sink?(event) }
  }
  func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
    guard session.isRunning,let pixels=CMSampleBufferGetImageBuffer(buffer) else { return }
    previewFrames?.publish(pixels)
    guard sessionID != "preview" else { return }
    let time=CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(buffer))
    if lastFrame >= 0 && time-lastFrame<0.1 { return };lastFrame=time;totalFrames += 1
    let videoTime=coursePlaybackTime?()
    frameAspect=Double(CVPixelBufferGetWidth(pixels))/Double(CVPixelBufferGetHeight(pixels))
    let request=VNDetectHumanBodyPoseRequest()
    var state="no_person", points=[String:Any](), phase:String?
    do {
      try VNImageRequestHandler(cvPixelBuffer:pixels,orientation:.up,options:[:]).perform([request])
      let observations=request.results ?? []
      if observations.count>1 { state="multiple_people" }
      else if let body=observations.first {
        let all=try body.recognizedPoints(.all)
        let names:[VNHumanBodyPoseObservation.JointName]=[.leftShoulder,.rightShoulder,.leftHip,.rightHip,.leftWrist,.rightWrist,.leftElbow,.rightElbow,.leftAnkle,.rightAnkle,.nose]
        let usable=names.allSatisfy { name in guard let p=all[name] else {return false};return p.confidence>=0.6 && p.location.x>0.02 && p.location.x<0.98 && p.location.y>0.02 && p.location.y<0.98 }
        if usable {
          validFrames += 1;state="tracking"
          for name in names { let p=all[name]!; points[name.rawValue.rawValue]=["x":p.location.x,"y":p.location.y,"confidence":p.confidence] }
          for name in [VNHumanBodyPoseObservation.JointName.leftKnee, .rightKnee] {
            if let p=all[name], p.confidence>=0.6 { points[name.rawValue.rawValue]=["x":p.location.x,"y":p.location.y,"confidence":p.confidence] }
          }
          let shoulder=(all[.leftShoulder]!.location.y+all[.rightShoulder]!.location.y)/2
          let hip=(all[.leftHip]!.location.y+all[.rightHip]!.location.y)/2, torso=shoulder-hip
          let a=all[.leftWrist]!.location.y,b=all[.rightWrist]!.location.y
          if torso>0.08 {
            if a<hip+torso*0.35 && b<hip+torso*0.35 { phase="low" }
            else if a>shoulder-torso*0.25 && b>shoulder-torso*0.25 && a<shoulder+torso*0.5 && b<shoulder+torso*0.5 { phase="raised" }
          }
        } else { state="low_confidence" }
      }
    } catch { state="recognition_error" }
    // Passing through intermediate arm heights is normal; only invalid tracking
    // resets the half cycle. A stable neutral phase never advances it.
    matchFrame(pixels,time:time,videoTime:videoTime,tracking:state == "tracking" || state == "low_confidence")
    currentPhase = state == "tracking" ? (phase ?? "moving") : "unavailable"
    counter.update(phase: state == "tracking" ? (phase ?? "moving") : nil,timestamp:time)
    if lastEvent<0 || time-lastEvent>=0.25 { lastEvent=time;emit(status:state,points:points) }
  }
}
final class PixelBufferTexture: NSObject, FlutterTexture {
  private let registry: FlutterTextureRegistry
  private let lock=NSLock()
  private var pixels: CVPixelBuffer?
  private(set) var id: Int64 = -1
  var hasFrame: Bool {lock.lock();defer {lock.unlock()};return pixels != nil}
  init(_ registry: FlutterTextureRegistry) {
    self.registry=registry
    super.init()
    id=registry.register(self)
  }
  func publish(_ buffer: CVPixelBuffer) {
    lock.lock();pixels=buffer;lock.unlock()
    DispatchQueue.main.async { self.registry.textureFrameAvailable(self.id) }
  }
  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock();defer {lock.unlock()}
    return pixels.map {Unmanaged.passRetained($0)}
  }
}

final class CourseVideoFrames: NSObject {
  let texture: PixelBufferTexture
  private let player: AVPlayer
  private let context=CIContext()
  private var output: AVPlayerItemVideoOutput?
  private var item: AVPlayerItem?
  private var displayLink: CADisplayLink?
  init(player: AVPlayer, registry: FlutterTextureRegistry) {
    self.player=player;texture=PixelBufferTexture(registry)
    super.init()
  }
  func load(_ url: URL) {
    pause()
    if let output,let item {item.remove(output)}
    let next=AVPlayerItem(url:url)
    let frames=AVPlayerItemVideoOutput(pixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
    next.add(frames);output=frames;item=next
    player.replaceCurrentItem(with:next)
    start()
  }
  func start() {
    guard displayLink == nil else {return}
    let link=CADisplayLink(target:self,selector:#selector(tick))
    link.preferredFramesPerSecond=15
    link.add(to:.main,forMode:.common);displayLink=link
  }
  func pause() {displayLink?.invalidate();displayLink=nil}
  @objc private func tick() {
    guard let output else {return}
    let time=output.itemTime(forHostTime:CACurrentMediaTime())
    guard output.hasNewPixelBuffer(forItemTime:time),
          let frame=output.copyPixelBuffer(forItemTime:time,itemTimeForDisplay:nil) else {return}
    var fitted: CVPixelBuffer?
    guard CVPixelBufferCreate(kCFAllocatorDefault,640,480,kCVPixelFormatType_32BGRA,
          [kCVPixelBufferIOSurfacePropertiesKey as String:[:]] as CFDictionary,&fitted) == kCVReturnSuccess,let fitted else {return}
    let image=CIImage(cvPixelBuffer:frame)
    let scale=min(640/image.extent.width,480/image.extent.height)
    let resized=image.transformed(by:CGAffineTransform(scaleX:scale,y:scale))
    let centered=resized.transformed(by:CGAffineTransform(translationX:(640-resized.extent.width)/2,y:(480-resized.extent.height)/2))
    let bounds=CGRect(x:0,y:0,width:640,height:480)
    context.render(centered.composited(over:CIImage(color:.black).cropped(to:bounds)),to:fitted)
    texture.publish(fitted)
  }
}
