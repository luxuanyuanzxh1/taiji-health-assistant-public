import AVFoundation
import Flutter
import UIKit

final class AudioService: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate, FlutterStreamHandler {
  private let synthesizer = AVSpeechSynthesizer()
  private var utterance: AVSpeechUtterance?
  private var pendingUtterance: AVSpeechUtterance?
  private var cancellingSpeech = false
  private var stopCompletions: [([String: Any]) -> Void] = []
  private var stopTimeout: DispatchWorkItem?
  private var player: AVAudioPlayer?
  private var track: String?
  private var musicVolume: Float = 0.6
  private var sink: FlutterEventSink?
  private var sequence: Int64 = 0
  private var observers: [NSObjectProtocol] = []
  private var cloudTask: URLSessionDataTask?
  private var cloudPlayer: AVAudioPlayer?
  private var cloudGeneration = 0
  private var cloudCompletion: (([String: Any]) -> Void)?
  private lazy var cloudSession: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.connectionProxyDictionary = [:]
    config.urlCache = nil
    config.httpShouldSetCookies = false
    config.timeoutIntervalForRequest = 35
    config.timeoutIntervalForResource = 40
    return URLSession(configuration: config)
  }()

  override init() {
    super.init()
    synthesizer.delegate = self
    for name in [UIApplication.didEnterBackgroundNotification, UIScene.didEnterBackgroundNotification, AVAudioSession.interruptionNotification] {
      observers.append(NotificationCenter.default.addObserver(forName:name, object:nil, queue:.main) { [weak self] note in
        if name == AVAudioSession.interruptionNotification,
           (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) != AVAudioSession.InterruptionType.began.rawValue { return }
        self?.suspend()
      })
    }
  }
  deinit { observers.forEach(NotificationCenter.default.removeObserver) }
  var state: [String: Any] {
    ["speech_status": speechStatus,
     "music_status": player == nil ? "stopped" : (player!.isPlaying ? "playing" : "paused"),
     "track_id": track as Any? ?? NSNull(), "position_seconds":player?.currentTime ?? 0]
  }
  private var speechStatus: String {
    if synthesizer.isSpeaking || cloudPlayer?.isPlaying == true { return "speaking" }
    return cloudTask == nil ? "idle" : "generating"
  }
  private func activate() throws {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playback, mode:.default, options:[.mixWithOthers])
    try session.setActive(true)
  }
  func speak(text: String, volume: Double) -> [String: Any] {
    guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, volume.isFinite, (0...1).contains(volume) else {
      return reply("error", "朗读内容或音量无效")
    }
    guard UIApplication.shared.applicationState == .active else { return reply("unavailable", "请回到前台后主动朗读") }
    guard let voice = AVSpeechSynthesisVoice(language:"zh-CN") else { return reply("unavailable", "此设备没有可用的中文系统语音") }
    guard stopCompletions.isEmpty else { return reply("error", "语音正在停止，请等待系统结果后再朗读") }
    cancelCloud()
    do { try activate() } catch { return reply("error", "系统音频暂不可用") }
    let next = AVSpeechUtterance(string:text)
    next.voice = voice; next.volume = Float(volume)
    if utterance == nil && !synthesizer.isSpeaking {
      submit(next)
    } else {
      // Do not enqueue a replacement behind an asynchronous native cancellation.
      pendingUtterance = next
      cancelCurrentSpeech()
    }
    return reply("ok", "朗读请求已接受", ["accepted":true])
  }
  private func submit(_ next: AVSpeechUtterance) {
    utterance = next; cancellingSpeech = false
    synthesizer.speak(next)
  }
  func stopSpeech(completion: (([String: Any]) -> Void)? = nil) {
    cancelCloud()
    pendingUtterance = nil
    if let completion = completion {
      stopCompletions.append(completion)
      if stopTimeout == nil {
        let timeout = DispatchWorkItem { [weak self] in
          guard let self = self else { return }
          self.stopTimeout = nil
          let callbacks = self.stopCompletions; self.stopCompletions.removeAll()
          // A deadline is a failure receipt, never permission to invent idle.
          let response = reply("error", "系统尚未确认语音停止，请重试", self.state)
          callbacks.forEach { $0(response) }
        }
        stopTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline:.now()+2, execute:timeout)
      }
    }
    if utterance == nil && !synthesizer.isSpeaking { confirmStoppedSpeech() }
    else { cancelCurrentSpeech() }
  }
  func speakCloud(text: String, volume: Double, completion: @escaping ([String: Any]) -> Void) {
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 500,
          volume.isFinite, (0...1).contains(volume) else {
      completion(reply("error", "请输入1至500字的朗读内容及有效音量")); return
    }
    guard UIApplication.shared.applicationState == .active else {
      completion(reply("unavailable", "请回到前台后主动朗读")); return
    }
    guard stopCompletions.isEmpty else {
      completion(reply("error", "语音正在停止，请稍后再试")); return
    }
    let expected = cloudGeneration + 1
    stopSpeech { [weak self] stopped in
      guard let self = self else { return }
      guard stopped["status"] as? String == "ok" else { completion(stopped); return }
      guard self.cloudGeneration == expected, UIApplication.shared.applicationState == .active else {
        completion(reply("cancelled", "已取消语音生成")); return
      }
      guard var request = CloudVoiceConnection.shared.request(path:"v1/tts") else { completion(reply("unavailable","请先连接 MiniMax，或使用系统朗读。"));return }
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try? JSONSerialization.data(withJSONObject: ["model":"speech-2.8-turbo","text":text,"stream":false,"language_boost":"Chinese","voice_setting":["voice_id":"Chinese (Mandarin)_Warm_Girl","speed":0.95,"vol":1,"pitch":0],"audio_setting":["sample_rate":32000,"bitrate":128000,"format":"mp3","channel":1],"output_format":"hex"])
      self.cloudCompletion = completion
      self.cloudTask = self.cloudSession.dataTask(with: request) { [weak self] data, response, error in
        let decoded = data.flatMap {decodeCloudAudio($0,mime:(response as? HTTPURLResponse)?.mimeType)}
        DispatchQueue.main.async {
          guard let self = self, self.cloudGeneration == expected else { return }
          self.cloudTask = nil
          guard error == nil, let http = response as? HTTPURLResponse, let data = data else {
            self.finishCloud(reply("error", "语音服务未连接或网络不可达，请切回系统朗读")); return
          }
          guard http.statusCode == 200 else {
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let message = body?["message"] as? String ?? "语音生成未完成，请切回系统朗读"
            self.finishCloud(reply("error", String(message.prefix(200)))); return
          }
          guard let decoded, UIApplication.shared.applicationState == .active else {
            let body=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
            let code=(body?["base_resp"] as? [String:Any])?["status_code"] as? Int
            let message = code == 1004 ? "MiniMax 密钥验证失败，请检查密钥。" : (code == 1008 ? "MiniMax 额度不足，请检查账户余额。" : "没有收到可播放的语音，请重试。")
            self.finishCloud(reply("error", message)); return
          }
          do {
            try self.activate()
            let voice = try AVAudioPlayer(data: decoded)
            voice.delegate = self
            voice.volume = Float(volume)
            self.cloudPlayer = voice
            guard voice.play() else { throw NSError(domain: "TaijiAudio", code: 1) }
            self.player?.volume = self.musicVolume * 0.25
            self.finishCloud(reply("ok", "温柔声音正在朗读", self.state))
          } catch {
            self.cloudPlayer = nil
            self.finishCloud(reply("error", "温柔声音播放失败，可切回系统朗读"))
          }
        }
      }
      self.emit("speech_status", status: "generating")
      self.cloudTask?.resume()
    }
  }
  private func finishCloud(_ response: [String: Any]) {
    let callback = cloudCompletion
    cloudCompletion = nil
    emit("speech_status", status: speechStatus)
    callback?(response)
  }
  private func cancelCloud() {
    cloudGeneration += 1
    cloudTask?.cancel(); cloudTask = nil
    cloudPlayer?.stop(); cloudPlayer = nil
    player?.volume = musicVolume
    finishCloud(reply("cancelled", "已取消温柔朗读", state))
  }
  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    guard cloudPlayer === player else { return }
    cloudPlayer = nil
    self.player?.volume = musicVolume
    emit("speech_status", status: speechStatus)
  }
  func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
    audioPlayerDidFinishPlaying(player, successfully: false)
  }
  private func cancelCurrentSpeech() {
    cancellingSpeech = true
    let current = utterance
    let stopped = synthesizer.stopSpeaking(at:.immediate)
    // Unspoken utterances have no didCancel callback. Only a successful native
    // stop plus an actually idle synthesizer can finish that path immediately.
    if stopped && !synthesizer.isSpeaking {
      if let current = current { finished(current) }
      else { confirmStoppedSpeech() }
    }
  }
  private func confirmStoppedSpeech() {
    guard utterance == nil, pendingUtterance == nil, !synthesizer.isSpeaking else { return }
    cancellingSpeech = false; player?.volume = musicVolume
    emit("speech_status",status:"idle")
    stopTimeout?.cancel(); stopTimeout = nil
    let callbacks = stopCompletions; stopCompletions.removeAll()
    let response = reply("ok", "语音已由系统确认停止", state)
    callbacks.forEach { $0(response) }
  }
  func music(action: String, trackID: String, volume: Double) -> [String: Any] {
    guard ["play","pause","stop"].contains(action), ["tea","rest","sleep"].contains(trackID), volume.isFinite, (0...1).contains(volume) else {
      return reply("error", "音景参数无效")
    }
    musicVolume = Float(volume)
    if action == "stop" { stopMusic(); return reply("ok", "音景已停止", state) }
    if action == "pause" { player?.pause(); emit("music_status",status: player == nil ? "stopped" : "paused"); return reply("ok", "音景已暂停", state) }
    guard UIApplication.shared.applicationState == .active else { return reply("unavailable", "请回到前台后主动播放") }
    do {
      try activate()
      if track != trackID || player == nil {
        guard let url = Bundle.main.url(forResource:trackID, withExtension:"wav", subdirectory:"Audio") else { return reply("unavailable", "随包音景不可用") }
        player?.stop()
        player = try AVAudioPlayer(contentsOf:url)
        track = trackID
        player!.numberOfLoops = -1
        player!.prepareToPlay()
      }
      player!.volume = musicVolume * (speechStatus == "speaking" ? 0.25 : 1)
      guard player!.play() else { emit("music_status",status:"paused"); return reply("error", "系统未能开始播放", state) }
      emit("music_status",status:"playing")
      return reply("ok", "本地音景正在播放", state)
    } catch { return reply("error", "音景播放失败", state) }
  }
  func stopMusic() {
    player?.stop(); player = nil; track = nil
    emit("music_status",status:"stopped")
  }
  func suspend() {
    stopSpeech(); player?.pause()
    emit("music_status",status:player == nil ? "stopped" : "paused")
    try? AVAudioSession.sharedInstance().setActive(false, options:.notifyOthersOnDeactivation)
  }
  func clear(completion: @escaping ([String: Any]) -> Void) {
    stopMusic()
    stopSpeech { response in
      try? AVAudioSession.sharedInstance().setActive(false, options:.notifyOthersOnDeactivation)
      completion(response)
    }
  }
  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
    guard self.utterance === utterance else { return }
    player?.volume = musicVolume * 0.25
    emit("speech_status",status:"speaking")
    // stopSpeaking can return false before a submitted utterance starts. Keep
    // the cancellation intent and stop it as soon as the SDK reports its start.
    if cancellingSpeech { cancelCurrentSpeech() }
  }
  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { finished(utterance) }
  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { finished(utterance) }
  private func finished(_ value: AVSpeechUtterance) {
    // A delayed cancel from a replaced utterance cannot finish the new one.
    guard utterance === value else { return }
    utterance = nil; cancellingSpeech = false
    if let next = pendingUtterance {
      pendingUtterance = nil
      submit(next)
    } else { confirmStoppedSpeech() }
  }
  private func emit(_ type: String, status: String) {
    sequence += 1
    var event: [String: Any] = ["type":type,"status":status,"sequence":sequence,"timestamp_us":Int64(ProcessInfo.processInfo.systemUptime * 1_000_000)]
    if type == "music_status" { event["track_id"] = track as Any? ?? NSNull() }
    sink?(event)
  }
  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    emit("speech_status",status:state["speech_status"] as! String)
    emit("music_status",status:state["music_status"] as! String)
    return nil
  }
  func onCancel(withArguments arguments: Any?) -> FlutterError? { sink = nil; return nil }
}

func reply(_ status: String, _ message: String, _ data: [String: Any] = [:]) -> [String: Any] {
  ["status":status,"message":message,"data":data]
}
