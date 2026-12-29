import Flutter
import UIKit
import AVKit
import CryptoKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let voiceInput = VoiceInputService()
  private let chatStream = MiniMaxChatStream()
  private var chatStreamEvents: FlutterEventChannel?
  private lazy var chatSession = URLSession(configuration:.ephemeral)
  private var chatTask: URLSessionDataTask?
  private var voiceEvents: FlutterEventChannel?
  private let camera = CameraService()
  private var cameraEvents: FlutterEventChannel?
  private let health = HealthKitService()
  private let audio = AudioService()
  let trainingPlayer = AVPlayer()
  private var courseFrames: CourseVideoFrames!
  private var trainingPlayerSession: String?
  private var trainingVoiceEnabled=false
  private var previousTrainingMute=false
  private let reminders = ReminderService()
  private let exports = ExportService()
  private var events: FlutterEventChannel?
  private var store: LocalStore?
  private var channel: FlutterMethodChannel?
  private var assetLookup: ((String) -> String)?
  private let userCourses = UserCourseMedia()
  private var courseMediaChannel: FlutterMethodChannel?
  private var pendingAnalysis: [String: UUID] = [:]
  private var referenceRequest = 0
  private var courseIntent = 0
  override func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    NotificationCenter.default.addObserver(self, selector: #selector(cancelPendingCourse), name: UIApplication.willResignActiveNotification, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(stopTrainingVoiceAudio), name: UIApplication.didEnterBackgroundNotification, object: nil)
    let launched=super.application(application, didFinishLaunchingWithOptions: launchOptions)
    UNUserNotificationCenter.current().delegate=self
    return launched
  }
  override func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,withCompletionHandler completionHandler:@escaping ()->Void) {
    guard response.notification.request.identifier == "app.taiji.daily.v1" else {super.userNotificationCenter(center,didReceive:response,withCompletionHandler:completionHandler);return}
    UserDefaults.standard.set(true,forKey:"taiji.reminder.pending-open")
    channel?.invokeMethod("reminderTapped",arguments:nil)
    completionHandler()
  }
  func cancelCoursePlayback() {
    courseIntent += 1
    userCourses.cancelPendingPlayback()
  }
  @objc private func cancelPendingCourse() {
    cancelCoursePlayback()
    trainingPlayer.pause()
    courseFrames?.pause()
  }
  @objc private func stopTrainingVoiceAudio() {
    if trainingVoiceEnabled {trainingPlayer.isMuted=previousTrainingMute}
    trainingVoiceEnabled=false
    voiceInput.keepsTrainingAudioSession=false
  }
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    guard let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TaijiAppleBridge") else { return }
    assetLookup = { registrar.lookupKey(forAsset: $0) }
    _ = try? courseVideoStore().directory(.analysis)
    _ = try? courseVideoStore().directory(.playback)
    channel = FlutterMethodChannel(name: "app.taiji/apple.v1", binaryMessenger: registrar.messenger())
    userCourses.prepareAudio = { [weak self] completion in
      guard let self else { completion(reply("cancelled", "已取消")); return }
      let paused = self.audio.music(action: "pause", trackID: "tea", volume: 0.6)
      guard paused["status"] as? String == "ok" else { completion(paused); return }
      self.audio.stopSpeech(completion: completion)
    }
    courseMediaChannel = FlutterMethodChannel(name: "taiji/course_media", binaryMessenger: registrar.messenger())
    courseMediaChannel?.setMethodCallHandler { [weak self] call, result in self?.handleCourseMedia(call, result: result) }
    events = FlutterEventChannel(name:"app.taiji/events.v1", binaryMessenger:registrar.messenger())
    events?.setStreamHandler(audio)
    cameraEvents=FlutterEventChannel(name:"app.taiji/camera.v1",binaryMessenger:registrar.messenger())
    cameraEvents?.setStreamHandler(camera)
    voiceEvents=FlutterEventChannel(name:"app.taiji/voice.v1",binaryMessenger:registrar.messenger())
    voiceEvents?.setStreamHandler(voiceInput)
    chatStreamEvents=FlutterEventChannel(name:"app.taiji/chat.v1",binaryMessenger:registrar.messenger())
    chatStreamEvents?.setStreamHandler(chatStream)
    camera.registerPreview(registrar.textures())
    courseFrames=CourseVideoFrames(player:trainingPlayer,registry:registrar.textures())
    camera.coursePlaybackTime = { [weak self] in
      guard let player=self?.trainingPlayer, player.rate > 0 else { return nil }
      let time=player.currentTime().seconds
      return time.isFinite ? time : nil
    }
    channel?.setMethodCallHandler { [weak self] call, result in self?.handle(call, result: result) }
  }
  private func courseSHA256(_ fileURL: URL) throws -> String {
    let file = try FileHandle(forReadingFrom: fileURL)
    defer { try? file.close() }
    var digest = SHA256()
    while let bytes = try file.read(upToCount: 1024 * 1024), !bytes.isEmpty {
      digest.update(data: bytes)
    }
    return digest.finalize().map { String(format: "%02x", $0) }.joined()
  }
  private var courseFiles: CourseVideoStore?
  private func courseVideoStore() throws -> CourseVideoStore {
    if let courseFiles { return courseFiles }
    guard let originalKey = assetLookup?("assets/videos/catalog.json"),
          let playbackKey = assetLookup?("assets/videos/playback_catalog.json"),
          let original = Bundle.main.path(forResource: originalKey, ofType: nil),
          let playback = Bundle.main.path(forResource: playbackKey, ofType: nil) else {
      throw courseError("课程目录不可用。")
    }
    let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    let store = CourseVideoStore(support: support, analysisCatalog: URL(fileURLWithPath: original), playbackCatalog: URL(fileURLWithPath: playback))
    courseFiles = store
    return store
  }

  private func courseError(_ message: String) -> NSError {
    NSError(domain: "TaijiCourse", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
  }

  // A website URL is never a local reference video. The user can import the original file.
  private func localReference(_ id: String) throws -> (url: URL, sha: String?) {
    if let number = Int(id), String(format: "%03d", number) == id {
      return try courseVideoStore().trainingVideo(number)
    }
    guard let url = userCourses.localVideoURL(for: id) else {
      throw courseError("请先导入本机视频再分析。")
    }
    return (url, nil)
  }

  private func localPlayback(_ id: String) throws -> URL {
    if let number = Int(id), String(format: "%03d", number) == id {
      return try courseVideoStore().trainingVideo(number).url
    }
    return try localReference(id).url
  }

  private func handleCourseMedia(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    let id = args?["id"] as? String ?? ""
    switch call.method {
    case "listAvailableBuiltIns":
      do {
        result(try courseVideoStore().availablePlaybackIDs())
      } catch { result(FlutterError(code: "unavailable", message: error.localizedDescription, details: nil)) }
    case "listAnalyzed":
      camera.listAnalyzed { response in
        let data = response["data"] as? [String: Any]
        result(data?["ids"] as? [String] ?? [])
      }
    case "cancelAnalysis":
      pendingAnalysis.removeValue(forKey: id)
      camera.cancelAnalysis(id: id)
      result(nil)
    case "clearReference", "setReference":
      referenceRequest += 1
      let request = referenceRequest
      let clearing = call.method == "clearReference"
      let local = clearing ? nil : try? localReference(id)
      camera.selectReference(id: local == nil ? nil : id, path: local?.url.path) { response in
        if clearing { result(nil); return }
        result(request == self.referenceRequest && local != nil && response["status"] as? String == "ok")
      }
    case "analyzeCourse":
      do {
        guard pendingAnalysis[id] == nil else { throw courseError("这节课正在分析。") }
        let file = try localReference(id)
        let request = UUID()
        pendingAnalysis[id] = request
        DispatchQueue.global(qos: .userInitiated).async {
          let intact = file.sha.map { (try? self.courseSHA256(file.url)) == $0 } ?? true
          DispatchQueue.main.async {
            guard self.pendingAnalysis[id] == request else {
              result(FlutterError(code: "cancelled", message: "已取消分析。", details: nil)); return
            }
            guard intact else {
              self.pendingAnalysis.removeValue(forKey: id)
              result(FlutterError(code: "unavailable", message: "课程文件不完整，请重新导入。", details: nil)); return
            }
            self.camera.analyzeReference(id: id, path: file.url.path) { response in
              if self.pendingAnalysis[id] == request { self.pendingAnalysis.removeValue(forKey: id) }
              guard response["status"] as? String == "ok" else {
                result(FlutterError(code: response["status"] as? String ?? "error", message: response["message"] as? String, details: nil)); return
              }
              var data = response["data"] as? [String: Any] ?? [:]
              data["id"] = id
              data["durationSeconds"] = data["duration"]
              result(data)
            }
          }
        }
      } catch {
        result(FlutterError(code: "unavailable", message: error.localizedDescription, details: nil))
      }
    default:
      let handled = userCourses.handle(call) { response in
        guard let reply = response as? [String: Any], let status = reply["status"] as? String else {
          result(response); return
        }
        if status == "cancelled" { result(nil); return }
        guard status == "ok" else {
          result(FlutterError(code: status, message: reply["message"] as? String, details: nil)); return
        }
        let data = reply["data"] as? [String: Any] ?? [:]
        switch call.method {
        case "listUserCourses": result(data["courses"] ?? [])
        case "importVideo", "captureVideo", "addLink": result(data["course"])
        default: result(nil)
        }
      }
      if !handled { result(FlutterMethodNotImplemented) }
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "cancelCourse":
      cancelCoursePlayback()
      result(reply("ok", ""))
    case "playCourse":
      guard let number = args["number"] as? Int,
            let root = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController else {
        result(reply("error", "课程信息不可用，请重试。")); return
      }
      let fileURL: URL
      let expectedSHA: String
      do {
        (fileURL, expectedSHA) = try courseVideoStore().video(number, role: .playback)
      } catch {
        result(reply("unavailable", error.localizedDescription)); return
      }
      courseIntent += 1
      let intent = courseIntent
      DispatchQueue.global(qos: .userInitiated).async {
        let actualSHA = try? self.courseSHA256(fileURL)
        DispatchQueue.main.async {
          guard self.courseIntent == intent, UIApplication.shared.applicationState == .active else {
            result(reply("cancelled", "已取消打开课程")); return
          }
          guard actualSHA == expectedSHA else {
            result(reply("unavailable", "此课程文件不完整或已损坏，请连接 Mac 重新导入。")); return
          }
          let musicResult = self.audio.music(action: "pause", trackID: "tea", volume: 0.6)
          guard musicResult["status"] as? String == "ok" else { result(musicResult); return }
          self.audio.stopSpeech { response in
            guard response["status"] as? String == "ok" else { result(response); return }
            guard self.courseIntent == intent, UIApplication.shared.applicationState == .active else {
              result(reply("cancelled", "已取消打开课程")); return
            }
            let player = AVPlayerViewController()
            player.allowsPictureInPicturePlayback = false
            player.player = AVPlayer(url: fileURL)
            var presenter = root
            while let next = presenter.presentedViewController { presenter = next }
            presenter.present(player, animated: true) {
              guard self.courseIntent == intent, UIApplication.shared.applicationState == .active else {
                player.dismiss(animated: false)
                result(reply("cancelled", "已取消打开课程")); return
              }
              player.player?.play()
              result(reply("ok", "已打开本机视频"))
            }
          }
        }
      }
    case "webSyncStatus", "webSyncSnapshot", "commitWebSync":
      do {
        if store == nil {store=try LocalStore()}
        if call.method == "webSyncStatus" {
          let sync=try store!.load(mode:"web_sync") ?? [:]
          result(reply("ok","",["endpoint":sync["endpoint"] ?? "","last_sync":sync["last_sync"] ?? NSNull()]));return
        }
        if call.method == "webSyncSnapshot" {
          var modes=[String:[String:Any]]()
          for mode in ["healthkit","settings","health_sync"] {modes[mode]=try store!.load(mode:mode) ?? [:]}
          result(reply("ok","",["modes":modes,"sync":try store!.load(mode:"web_sync") ?? [:]]));return
        }
        guard let expected=args["expected"] as? [String:[String:Any]],let modes=args["modes"] as? [String:[String:Any]],let sync=args["sync"] as? [String:Any] else {
          result(reply("error","同步资料格式无效。"));return
        }
        try store!.commitWebSync(expected:expected,modes:modes,sync:sync)
        result(reply("ok","手机资料与网页已合并保存。"))
      } catch {result(reply("conflict","手机记录在同步期间已改变，原记录保留，请重试同步。"))}
    case "prepareRecordImport", "writePersonalMemory":
      do {
        if store == nil { store = try LocalStore() }
        if call.method == "prepareRecordImport" { try store!.prepareRecordImport() }
        else {
          guard let markdown=args["markdown"] as? String, markdown.utf8.count <= 500_000 else {
            result(FlutterError(code:"invalid_arguments",message:"档案内容无效",details:nil));return
          }
          try store!.writePersonalMemory(markdown)
        }
        result(nil)
      } catch {
        result(FlutterError(code:"storage_error",message:"记录备份或档案保存未完成，原记录保留",details:nil))
      }
    case "load", "save", "clearAll":
      do {
        if store == nil { store = try LocalStore() }
        if call.method == "clearAll" {
          health.cancel()
          guard voiceInput.cancel() else {result(FlutterError(code:"storage_error",message:"录音删除未完成，尚未清除记录，请重试",details:nil));return}
          camera.stop {_ in }
          guard CloudVoiceConnection.shared.disconnect() else {result(FlutterError(code:"storage_error",message:"语音配对删除未完成，尚未清除记录，请解锁后重试",details:nil));return}
          audio.clear { response in
            guard response["status"] as? String == "ok" else {
              result(FlutterError(code:"storage_error",message:"系统尚未确认音频停止，尚未删除本地记录，请重试",details:nil)); return
            }
            do { self.reminders.clear(); try self.exports.clear(); try self.store!.clearAll(); result(nil) }
            catch { result(FlutterError(code:"storage_error",message:"本地清理失败，未宣称删除完成",details:nil)) }
          }
          return
        }
        guard let mode = args["mode"] as? String, ["healthkit", "settings"].contains(mode) else {
          result(FlutterError(code: "invalid_arguments", message: "无效的存储模式", details: nil)); return
        }
        if call.method == "load" { result(try store!.load(mode: mode)); return }
        guard let payload = args["payload"] as? [String: Any] else {
          result(FlutterError(code: "invalid_arguments", message: "无效的存储内容", details: nil)); return
        }
        try store!.save(mode: mode, payload: payload)
        result(nil)
      } catch {
        result(FlutterError(code: "storage_error", message: "本地存储操作失败，未宣称保存成功", details: nil))
      }
    case "requestHealth":
      health.request { result($0) }
    case "cancelHealthSync":
      health.cancel(); result(["status":"ok", "message":"同步已停止", "data":[:]] as [String:Any])
    case "syncHealth", "healthClock", "commitHealthSync":
      do {
        if store == nil { store = try LocalStore() }
        if call.method == "syncHealth" { health.prepare(store:store!) { result($0) }; return }
        guard let id = args["batch_id"] as? String else { result(FlutterError(code:"invalid_arguments",message:"缺少读取批次",details:nil)); return }
        if call.method == "healthClock", let instants = args["instants"] as? [String] { result(health.clock(batchID:id,instants:instants)); return }
        if call.method == "commitHealthSync", let payload = args["payload"] as? [String:Any] { result(health.commit(batchID:id,payload:payload,store:store!)); return }
        result(FlutterError(code:"invalid_arguments",message:"无效同步参数",details:nil))
      } catch { result(["status":"error", "message":"本地存储不可用，原有记录保留。", "data":[:]] as [String:Any]) }
    case "jevStatus": result(reply("ok","",["connected":JevConnection.shared.connected,"consent":JevConnection.shared.consent]))
    case "configureJev", "authorizeJev", "authorizeJevCoach":
      guard let root=UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).flatMap({$0.windows}).first(where:{$0.isKeyWindow})?.rootViewController else {result(reply("error","无法打开 Jev 设置"));return}
      var presenter=root
      while let next=presenter.presentedViewController {presenter=next}
      if call.method == "configureJev" {JevConnection.shared.configure(from:presenter) {result($0)}}
      else if call.method == "authorizeJevCoach" {JevConnection.shared.authorizeCoach(from:presenter) {result($0)}}
      else {JevConnection.shared.authorize(from:presenter) {result($0)}}
    case "disableJevCoach": JevConnection.shared.disableCoach();result(reply("ok","已关闭 Jev 动作提醒。"))
    case "evaluateJevCoach":
      guard let payload=args["payload"] as? [String:Any] else {result(reply("error","缺少动作摘要"));return}
      JevConnection.shared.evaluateCoach(payload) {result($0)}
    case "disableJev": JevConnection.shared.disable();result(reply("ok","已关闭 Jev 健康摘要处理。"))
    case "evaluateJev":
      guard let payload=args["payload"] as? [String:Any] else {result(reply("error","缺少今日摘要"));return}
      JevConnection.shared.evaluate(payload) {result($0)}
    case "voiceStatus": result(reply("ok","",["connected":CloudVoiceConnection.shared.connected,"can_speak":CloudVoiceConnection.shared.canSpeak,"endpoint":"https://api.minimax.cn","recording_status":voiceInput.status]))
    case "configureMiniMax":
      guard let root=UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene}).flatMap({$0.windows}).first(where:{$0.isKeyWindow})?.rootViewController else {result(reply("error","无法打开密钥输入窗口"));return}
      var presenter=root
      while let next=presenter.presentedViewController {presenter=next}
      CloudVoiceConnection.shared.configureDirect(from:presenter) {result($0)}
    case "disconnectVoice":
      let cleaned=voiceInput.cancel();audio.stopSpeech {_ in };let disconnected=CloudVoiceConnection.shared.disconnect()
      result(reply(cleaned && disconnected ? "ok":"error",cleaned && disconnected ? "已断开本机语音配对；系统朗读和文字输入仍可用。":"未能确认录音或配对已删除，请解锁后重试。"))
    case "startVoice": voiceInput.start {result($0)}
    case "stopVoice": result(voiceInput.stop())
    case "cancelVoice": let ok=voiceInput.cancel();result(reply(ok ? "ok":"error",ok ? "已取消并删除录音或转写":"录音删除失败，请重试"))
    case "transcribeVoice": voiceInput.transcribe {result($0)}
    case "cancelCloudChat": chatStream.cancel(); chatTask?.cancel(); chatTask = nil; result(reply("ok","已请求取消联网聊天"))
    case "cloudChat":
      guard let text=args["text"] as? String, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, text.count <= 500 else {
        result(reply("error","请输入不超过500字的文字。")); return
      }
      guard var request=CloudVoiceConnection.shared.request(path:"v1/chat") else {
        result(reply("error","请先连接 MiniMax。")); return
      }
      request.setValue("application/json",forHTTPHeaderField:"Content-Type")
      let voice=args["voice"] as? Bool == true
      let context=args["context"] as? String ?? ""
      let purpose=args["purpose"] as? String ?? "chat"
      guard context.count <= 16000, ["chat","report","memory","command"].contains(purpose) else {
        result(reply("error","本轮记录过多，请缩小查询期间后重试。"));return
      }
      var body=MiniMaxChatPolicy.body(text:text,history:args["history"] as? [[String:String]] ?? [],voice:voice,context:context,purpose:purpose)
      let streamID=args["stream_id"] as? String
      body["stream"] = streamID != nil
      request.httpBody=try? JSONSerialization.data(withJSONObject:body)
      if let streamID {
        chatStream.start(request,id:streamID,completion:result)
        return
      }
      let task=chatSession.dataTask(with:request){data,response,error in
        DispatchQueue.main.async {
          guard error == nil, let http=response as? HTTPURLResponse, let data,
                let body=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else {
            result(reply("error","联网聊天未完成，请检查连接后重试。")); return
          }
          guard http.statusCode == 200, let choices=body["choices"] as? [[String:Any]], let message=choices.first?["message"] as? [String:Any],let answer=message["content"] as? String,!answer.isEmpty else {
            let code=(body["base_resp"] as? [String:Any])?["status_code"] as? Int
            let message: String
            if http.statusCode == 401 || code == 1004 { message="MiniMax 密钥验证失败，请检查密钥。" }
            else if code == 1008 { message="MiniMax 额度不足，请检查账户余额。" }
            else if http.statusCode == 429 || code == 1002 { message="请求太快，请稍等后重试。" }
            else { message="MiniMax 暂不可用，请稍后重试。" }
            result(reply("error",message)); return
          }
          result(reply("ok","",["text":answer]))
        }
      }
      chatTask=task; task.resume()
    case "voiceLatency":
      let allowed=Set(["asr_ms","first_reply_ms","reply_ms","first_audio_ms","total_ms"])
      let values=args.filter {allowed.contains($0.key) && $0.value is Int}
      do {
        let directory=try FileManager.default.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let data=try JSONSerialization.data(withJSONObject:values)
        try data.write(to:directory.appendingPathComponent("taiji_voice_latency.json"),options:[.atomic,.completeFileProtection])
        result(reply("ok",""))
      } catch {result(reply("error","未能保存耗时统计"))}
    case "audioStatus": result(reply("ok","已查询系统音频状态",audio.state))
    case "speak":
      guard let text = args["text"] as? String, let volume = args["volume"] as? Double else { result(reply("error","朗读参数无效")); return }
      result(audio.speak(text:text,volume:volume))
    case "speakCloud":
      guard let text = args["text"] as? String, let volume = args["volume"] as? Double else { result(reply("error","朗读参数无效")); return }
      audio.speakCloud(text:text,volume:volume) { result($0) }
    case "stopSpeech": audio.stopSpeech { result($0) }
    case "music":
      guard let action = args["action"] as? String, let track = args["track_id"] as? String, let volume = args["volume"] as? Double else { result(reply("error","音景参数无效")); return }
      result(audio.music(action:action,trackID:track,volume:volume))
    case "consumeReminderTap":
      let pending=UserDefaults.standard.bool(forKey:"taiji.reminder.pending-open")
      UserDefaults.standard.removeObject(forKey:"taiji.reminder.pending-open")
      result(reply("ok","",["pending":pending]))
    case "reminderStatus": reminders.status { result($0) }
    case "reminders": reminders.set(args) { result($0) }
    case "export":
      guard let format = args["format"] as? String, let payload = args["payload"] as? [String:Any] else { result(reply("error","导出参数无效")); return }
      let root = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }.first { $0.isKeyWindow }?.rootViewController
      exports.export(format:format,payload:payload,from:root) { result($0) }
    case "appInfo": result(reply("ok","",["version":Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "未知","build":Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "未知"]))
    case "trainingVoiceMode":
      guard let enabled=args["enabled"] as? Bool else {result(reply("error","缺少语音控制状态"));return}
      if enabled && !trainingVoiceEnabled {previousTrainingMute=trainingPlayer.isMuted}
      trainingVoiceEnabled=enabled
      voiceInput.keepsTrainingAudioSession=enabled
      trainingPlayer.isMuted=enabled ? true:previousTrainingMute
      result(reply("ok","",["enabled":enabled,"course_muted":trainingPlayer.isMuted]))
    case "videoTextures":
      let seconds=trainingPlayer.currentTime().seconds
      result(reply("ok","",["camera":camera.textureID,"course":courseFrames.texture.id,
        "camera_ready":camera.previewHasFrame,"camera_running":camera.session.isRunning,
        "course_ready":courseFrames.texture.hasFrame,"course_playing":trainingPlayer.rate > 0,
        "course_seconds":seconds.isFinite ? seconds : 0]))
    case "prepareCourseVideo":
      guard let courseID=args["course_id"] as? String else {result(reply("error","缺少课程"));return}
      do {
        let url=try localPlayback(courseID)
        trainingPlayer.pause()
        courseFrames.load(url)
        trainingPlayerSession=nil
        result(reply("ok",""))
      } catch {result(reply("unavailable","本机课程视频不可用，请检查课程是否已导入。"))}
    case "stopCamera":
      trainingPlayer.pause()
      courseFrames.pause()
      camera.stop {result($0)}
    case "startCamera":
      guard let id=args["session_id"] as? String,!id.isEmpty else {result(reply("error","缺少训练会话"));return}
      let courseID = args["course_id"] as? String
      var lessonURL: URL?
      if let courseID {
        do { lessonURL = try localPlayback(courseID) }
        catch { result(reply("unavailable", "课程音频不可用，请检查本机视频。")); return }
      }
      camera.start(id:id) { response in
        guard response["status"] as? String == "ok" else { self.courseFrames.pause();result(response);return }
        guard let lessonURL else { result(response);return }
        do {
          if self.trainingVoiceEnabled {
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord,mode:.default,options:[.defaultToSpeaker])
          } else {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
          }
          try AVAudioSession.sharedInstance().setActive(true)
          if self.trainingPlayerSession != id {
            self.trainingPlayer.pause()
            self.courseFrames.load(lessonURL)
            self.trainingPlayerSession = id
          }
          self.courseFrames.start()
          self.trainingPlayer.play()
          result(response)
        } catch {
          self.camera.stop { _ in result(reply("unavailable", "课程声音无法播放，请检查手机音频设置。")) }
        }
      }
    default: result(FlutterMethodNotImplemented)
    }
  }
}
