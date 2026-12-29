import AVFoundation
import Flutter
import UIKit
import TaijiVoice
import Darwin

final class VoiceInputService:NSObject,FlutterStreamHandler {
  private var engine:AVAudioEngine?, writer:AVAudioFile?, file:URL?, task:URLSessionDataTask?
  private let audioLock=NSLock()
  private var meterPower:Float = -120, writeFailed=false
  private var inputSignal=VoiceInputSignal()
  private var detector:VoiceActivityDetector?, detectedSpeech=false, turnComplete=false, detectionFailed=false
  private let validationEnabled=ProcessInfo.processInfo.arguments.contains("taiji-voice-check")
  private var validationSignalReported=false, validationSpeechReported=false
  private var recordingStarted:Date?
  private let files=VoiceRecordingFiles()
  private var silenceTimer:Timer?
  private var ownsAudioSession=false, cleanupFailed=false
  private var sink:FlutterEventSink?, generation=0
  private var completion:(([String:Any])->Void)?
  private(set) var status="idle"
  var keepsTrainingAudioSession=false
  private let network=URLSession(configuration:.ephemeral)
  override init(){super.init();trace("validation_ready");do {try files.cleanup()} catch {cleanupFailed=true};NotificationCenter.default.addObserver(self,selector:#selector(background),name:UIApplication.didEnterBackgroundNotification,object:nil);NotificationCenter.default.addObserver(self,selector:#selector(interruption),name:AVAudioSession.interruptionNotification,object:nil);NotificationCenter.default.addObserver(self,selector:#selector(connectionChanged),name:Notification.Name("TaijiVoiceConnectionChanged"),object:nil)}
  func onListen(withArguments arguments:Any?,eventSink events:@escaping FlutterEventSink)->FlutterError? {sink=events;return nil}
  func onCancel(withArguments arguments:Any?)->FlutterError?{sink=nil;return nil}
  private func trace(_ event:String){if validationEnabled {print("TAIJI_VOICE_CHECK \(event)");fflush(stdout)}}
  private func emit(_ state:String){status=state;trace("state=\(state)");sink?(["status":state])}
  @objc private func connectionChanged(){sink?(["status":status,"connected":CloudVoiceConnection.shared.connected,"can_speak":CloudVoiceConnection.shared.canSpeak])}
  @objc private func background(){cancel()}
  @objc private func interruption(_ notification:Notification){
    guard (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else{return}
    cancel()
  }
  func start(completion:@escaping ([String:Any])->Void){
    guard CloudVoiceConnection.shared.connected else {completion(reply("unavailable","请先连接 MiniMax，文字输入仍可用。"));return}
    guard ["idle","ready","quiet","input_unavailable","detection_failed"].contains(status) else {completion(reply("error","已有录音或转写正在处理"));return}
    guard cancel() else {completion(reply("error","旧录音清理未完成，请重试取消录音。"));return};let token=generation
    AVAudioApplication.requestRecordPermission {allowed in DispatchQueue.main.async {
      guard token==self.generation,UIApplication.shared.applicationState == .active else {completion(reply("cancelled","录音已取消"));return}
      guard allowed else {completion(reply("denied","麦克风未允许；可以继续输入文字。"));return}
      do {
        let url=try self.files.create();self.file=url
        let audio=AVAudioSession.sharedInstance();try audio.setCategory(.playAndRecord,mode:.default,options:[.defaultToSpeaker]);try audio.setActive(true);self.ownsAudioSession=true
        let engine=AVAudioEngine(), input=engine.inputNode, format=input.outputFormat(forBus:0)
        self.detector=try VoiceActivityDetector(inputFormat:format)
        let settings:[String:Any]=[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:format.sampleRate,AVNumberOfChannelsKey:format.channelCount,AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false]
        self.writer=try AVAudioFile(forWriting:url,settings:settings,commonFormat:format.commonFormat,interleaved:format.isInterleaved)
        self.engine=engine;self.recordingStarted=Date();self.meterPower = -120;self.writeFailed=false;self.inputSignal=VoiceInputSignal()
        self.detectedSpeech=false;self.turnComplete=false;self.detectionFailed=false
        self.validationSignalReported=false;self.validationSpeechReported=false
        input.installTap(onBus:0,bufferSize:1024,format:format) { [weak self] buffer,_ in
          guard let self else{return}
          self.audioLock.lock();defer{self.audioLock.unlock()}
          do { try self.writer?.write(from:buffer) } catch { self.writeFailed=true }
          if let channel=buffer.floatChannelData?.pointee, buffer.frameLength>0 {
            self.meterPower=self.inputSignal.observe(UnsafeBufferPointer(start:channel,count:Int(buffer.frameLength)))
          }
          do {
            if let detector=self.detector {
              self.turnComplete=try detector.process(buffer)
              self.detectedSpeech=detector.hasSpeech
            }
          } catch { self.detectionFailed=true }
        }
        try engine.start()
        self.emit("recording")
        self.silenceTimer=Timer(timeInterval:0.10,repeats:true){[weak self] _ in
          guard let self,self.engine != nil,self.status=="recording" else{return}
          let elapsed=self.recordingStarted.map { Date().timeIntervalSince($0) } ?? 0
          self.audioLock.lock()
          let power=self.meterPower, failed=self.writeFailed, unavailable=self.inputSignal.isUnavailable(after:elapsed)
          let speech=self.detectedSpeech, complete=self.turnComplete, detectionFailed=self.detectionFailed
          self.audioLock.unlock()
          if failed { self.cancel(); return }
          if detectionFailed { self.cancel(state:"detection_failed"); return }
          if unavailable { self.cancel(state:"input_unavailable"); return }
          let level=max(0,min(1,(power+65)/45))
          if level > 0.1 && !self.validationSignalReported {self.validationSignalReported=true;self.trace("input_level_received")}
          if speech && !self.validationSpeechReported {self.validationSpeechReported=true;self.trace("speech_detected")}
          self.sink?(["status":"recording","level":level])
          if elapsed>=15 {
            if speech { _=self.stop() } else { self.cancel(state:"quiet") }
          } else if complete {
            _=self.stop()
          }
        }
        RunLoop.main.add(self.silenceTimer!,forMode:.common)
        completion(reply("ok","正在聆听。"))
      }catch{self.trace("start_failed");self.cancel();completion(reply("error","录音未启动，请继续使用文字输入。"))}
    }}
  }
  func stop()->[String:Any]{
    guard status=="recording" else {return reply("error","当前没有录音")}
    silenceTimer?.invalidate();silenceTimer=nil;stopEngine()
    releaseAudioSession()
    emit("ready");return reply("ok","录音结束。")
  }
  private func stopEngine() {
    if let engine { engine.inputNode.removeTap(onBus:0);engine.stop();self.engine=nil }
    audioLock.lock();writer=nil;detector=nil;audioLock.unlock();recordingStarted=nil
  }
  private func releaseAudioSession(){
    guard ownsAudioSession else{return}
    if !keepsTrainingAudioSession {try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)}
    ownsAudioSession=false
  }
  @discardableResult func cancel(state:String="idle")->Bool {
    generation += 1;silenceTimer?.invalidate();silenceTimer=nil;stopEngine();task?.cancel();task=nil
    do {try files.cleanup();file=nil;cleanupFailed=false} catch {cleanupFailed=true}
    releaseAudioSession()
    let callback=completion;completion=nil;emit(cleanupFailed ? "cleanup_failed":state);callback?(reply("cancelled","录音或转写已取消"))
    return !cleanupFailed
  }
  func transcribe(completion:@escaping ([String:Any])->Void){
    guard status=="ready",let file,let data=try? Data(contentsOf:file),data.count>44,data.count<=2000000,
          var request=CloudVoiceConnection.shared.request(path:"v1/asr") else {completion(reply("error","没有可转写的录音，请重新录制"));return}
    let token=generation;self.completion=completion
    let fileFormat: String
    if data.starts(with:Data("RIFF".utf8)) && data.dropFirst(8).starts(with:Data("WAVE".utf8)) { fileFormat="WAV" }
    else if data.starts(with:Data("caff".utf8)) { fileFormat="CAF" }
    else { fileFormat="未知格式" }
    let boundary="Taiji-\(UUID().uuidString)"
    request.setValue("multipart/form-data; boundary=\(boundary)",forHTTPHeaderField:"Content-Type")
    var payload=Data()
    func append(_ text:String){payload.append(Data(text.utf8))}
    for (name,value) in [("model","asr-1.0"),("response_format","json")] {
      append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
    }
    append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"voice.wav\"\r\nContent-Type: audio/wav\r\n\r\n")
    payload.append(data);append("\r\n--\(boundary)--\r\n");request.httpBody=payload;emit("transcribing")
    task=network.dataTask(with:request){data,response,error in DispatchQueue.main.async {
      guard token==self.generation else{return}
      let callback=self.completion;self.completion=nil;self.task=nil
      do {try self.files.cleanup();self.file=nil;self.cleanupFailed=false;self.emit("idle")} catch {self.cleanupFailed=true;self.emit("cleanup_failed");callback?(reply("error","转写结束，但本机录音删除失败，请重试取消录音。"));return}
      guard error==nil,let http=response as? HTTPURLResponse,let data,
            let body=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else {self.trace("asr_transport_failed");callback?(reply("error","转写未完成，请重试或输入文字"));return}
      guard http.statusCode==200,let text=body["text"] as? String else {
        self.trace("asr_http=\(http.statusCode)")
        let code=(body["base_resp"] as? [String:Any])?["status_code"] as? Int
        let message: String
        if code == 1004 || http.statusCode == 401 { message="MiniMax 密钥验证失败，请检查密钥。" }
        else if code == 1008 { message="MiniMax 额度不足，请检查账户余额。" }
        else {
          let detail=(body["detail"] as? String ?? (body["error"] as? [String:Any])?["message"] as? String ?? body["message"] as? String ?? "").lowercased()
          let category: String
          if detail.contains("format") || detail.contains("codec") || detail.contains("decode") {category="音频格式"}
          else if detail.contains("model") {category="模型"}
          else if detail.contains("quota") || detail.contains("balance") || detail.contains("credit") {category="额度"}
          else if detail.contains("file") || detail.contains("audio") {category="音频文件"}
          else {category="未分类"}
          message="语音识别未完成（HTTP \(http.statusCode)，\(category)，\(fileFormat)\(code.map { ", 服务码 \($0)" } ?? "")）。"
        }
        callback?(reply("error",message));return
      }
      self.trace(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? "asr_empty":"asr_success")
      callback?(reply("ok","转写完成。",["text":text]))
    }};task?.resume()
  }
}
