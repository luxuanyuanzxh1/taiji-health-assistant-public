import Foundation
import CryptoKit
import AVFoundation
import AVKit
import ImageIO
import Flutter
import UIKit
import UniformTypeIdentifiers

private struct UserCourseRecord: Codable {
  let id: UUID
  let title: String
  let kind: String
  let createdAt: Date
  var filename: String?
  var sha256: String?
  var durationSeconds: Int?
  var url: URL?
  var verifiedDirectVideo: Bool?
  var favorite = false
  var removed = false
}

private struct CourseImport {
  enum State { case added, existing, restored }
  let course: [String: Any]
  var state: State = .added

  var response: [String: Any] {
    let message: String
    switch state {
    case .added: message = "课程已保存"
    case .existing: message = "这门课程已在我的跟练中"
    case .restored: message = "已恢复到我的跟练"
    }
    return reply("ok", message, ["course": course, "duplicate": state != .added, "restored": state == .restored])
  }
}

private struct CourseMediaLibrary {
  let root: URL

  init() throws {
    let fm = FileManager.default
    let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    var directory = support.appendingPathComponent("UserCourseMedia", isDirectory: true)
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    var attributes = URLResourceValues()
    attributes.isExcludedFromBackup = true
    try directory.setResourceValues(attributes)
    root = directory
  }

  func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

  func list(includingRemoved: Bool = false) throws -> [UserCourseRecord] {
    let children = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    return try children.compactMap { child in
      guard let id = UUID(uuidString: child.lastPathComponent) else { return nil }
      let record = try read(id)
      return (includingRemoved || !record.removed) ? record : nil
    }.sorted {
      if $0.removed != $1.removed { return !$0.removed }
      return $0.createdAt > $1.createdAt
    }
  }

  private func read(_ id: UUID) throws -> UserCourseRecord {
    let data = try Data(contentsOf: folder(id).appendingPathComponent("course.json"))
    return try JSONDecoder().decode(UserCourseRecord.self, from: data)
  }

  func record(_ id: String?) throws -> UserCourseRecord {
    guard let id, let uuid = UUID(uuidString: id) else { throw MediaIssue.missing }
    let course = try read(uuid)
    guard !course.removed else { throw MediaIssue.missing }
    return course
  }

  func fields(_ course: UserCourseRecord) -> [String: Any] {
    var data: [String: Any] = ["id": course.id.uuidString, "title": course.title, "kind": course.kind, "favorite": course.favorite]
    data["durationSeconds"] = course.durationSeconds
    data["url"] = course.url?.absoluteString
    let cover = folder(course.id).appendingPathComponent("cover.jpg")
    if FileManager.default.fileExists(atPath: cover.path) { data["coverPath"] = cover.path }
    return data
  }

  func save(_ course: UserCourseRecord, in directory: URL) throws {
    try JSONEncoder().encode(course).write(to: directory.appendingPathComponent("course.json"), options: .atomic)
  }

  // Publish only after metadata, copied video and optional cover have finished writing.
  func insert(_ course: UserCourseRecord, files: (URL) throws -> Void = { _ in }) throws {
    let fm = FileManager.default
    let staging = root.appendingPathComponent(".pending-" + course.id.uuidString, isDirectory: true)
    try fm.createDirectory(at: staging, withIntermediateDirectories: false)
    defer { if fm.fileExists(atPath: staging.path) { try? fm.removeItem(at: staging) } }
    try files(staging)
    try save(course, in: staging)
    try fm.moveItem(at: staging, to: folder(course.id))
  }

  @MainActor private func reuse(_ id: UUID, sha256: String? = nil) throws -> CourseImport {
    // Hashing takes place off the UI thread. Re-read before changing metadata to preserve current favorites.
    var course = try read(id)
    let wasRemoved = course.removed
    let needsHash = sha256 != nil && course.sha256 == nil
    if wasRemoved || needsHash {
      course.removed = false
      if needsHash { course.sha256 = sha256 }
      try save(course, in: folder(id))
    }
    return CourseImport(course: fields(course), state: wasRemoved ? .restored : .existing)
  }

  @MainActor func addLink(_ link: URL) throws -> CourseImport {
    if let existing = try list(includingRemoved: true).first(where: { $0.url?.absoluteString == link.absoluteString }) {
      return try reuse(existing.id)
    }
    let name = Self.hasVideoExtension(link) ? link.deletingPathExtension().lastPathComponent : link.host
    let course = UserCourseRecord(id: UUID(), title: name?.removingPercentEncoding ?? name ?? "链接课程", kind: "link", createdAt: Date(), url: link)
    try insert(course)
    return CourseImport(course: fields(course))
  }

  private static func digest(_ url: URL) throws -> String {
    let input = try FileHandle(forReadingFrom: url)
    defer { try? input.close() }
    var hash = SHA256()
    while let part = try input.read(upToCount: 1024 * 1024), !part.isEmpty {
      hash.update(data: part)
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }

  func copyMovie(_ source: URL, course: UserCourseRecord) async throws -> CourseImport {
    let access = source.startAccessingSecurityScopedResource()
    defer { if access { source.stopAccessingSecurityScopedResource() } }
    let digest = try Self.digest(source)
    let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize
    for existing in try list(includingRemoved: true) {
      guard let name = existing.filename else { continue }
      let stored = folder(existing.id).appendingPathComponent(name)
      guard let storedSize = try? stored.resourceValues(forKeys: [.fileSizeKey]).fileSize, storedSize == size else { continue }
      // Older metadata has no digest. Read only same-size candidates and retain their original files.
      if try (existing.sha256 ?? Self.digest(stored)) == digest {
        return try await reuse(existing.id, sha256: digest)
      }
    }
    let asset = AVURLAsset(url: source)
    let playable = try await asset.load(.isPlayable)
    let tracks = try await asset.loadTracks(withMediaType: .video)
    guard playable, !tracks.isEmpty else { throw MediaIssue.invalidVideo }
    var complete = course
    complete.sha256 = digest
    let seconds = try await asset.load(.duration).seconds
    if seconds.isFinite, seconds > 0 { complete.durationSeconds = Int(seconds.rounded()) }
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 768, height: 768)
    let frameTime = CMTime(seconds: seconds.isFinite && seconds > 0 ? seconds * 0.25 : 0, preferredTimescale: 600)
    let frame: CGImage?
    do { frame = try await generator.image(at: frameTime).image }
    catch { frame = try? await generator.image(at: .zero).image }
    let ext = source.pathExtension
    let name = ext.isEmpty ? "video" : "video." + ext
    complete.filename = name
    try insert(complete) { staging in
      try FileManager.default.copyItem(at: source, to: staging.appendingPathComponent(name))
      if let frame, let writer = CGImageDestinationCreateWithURL(staging.appendingPathComponent("cover.jpg") as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
        CGImageDestinationAddImage(writer, frame, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        if !CGImageDestinationFinalize(writer) { throw CocoaError(.fileWriteUnknown) }
      }
    }
    return CourseImport(course: fields(complete))
  }

  static func webLink(_ raw: String) -> URL? {
    guard let parts = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
          ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
          let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
    return parts.url
  }

  // Resolving an external source is reserved for the user's explicit play action.
  static func playableRemoteVideo(_ url: URL) async -> AVURLAsset? {
    let asset = AVURLAsset(url: url)
    return await withTaskCancellationHandler {
      do {
        let (playable, protected) = try await asset.load(.isPlayable, .hasProtectedContent)
        guard playable, !protected, !(try await asset.loadTracks(withMediaType: .video)).isEmpty else { return nil }
        return asset
      } catch { return nil }
    } onCancel: {
      asset.cancelLoading()
    }
  }

  static func hasVideoExtension(_ url: URL) -> Bool {
    ["mp4", "m4v", "mov", "m3u8"].contains(url.pathExtension.lowercased())
  }
}

private enum MediaIssue: LocalizedError {
  case missing, invalidVideo
  var errorDescription: String? {
    switch self {
    case .missing: return "找不到这门课程，请刷新列表。"
    case .invalidVideo: return "这个文件无法作为视频播放，请选择其他视频。"
    }
  }
}

final class UserCourseMedia: NSObject, UIDocumentPickerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate, UIAdaptivePresentationControllerDelegate {
  private var pickerResult: FlutterResult?
  private var importTask: Task<Void, Never>?
  private var playbackObservation: NSKeyValueObservation?
  private var remotePlaybackTask: Task<Void, Never>?
  private var playbackTicket = 0
  // Installed by AppDelegate to release any speech/music session before playing or recording.
  var prepareAudio: ((@escaping ([String: Any]) -> Void) -> Void)?

  func localVideoURL(for id: String) -> URL? {
    guard let library = try? CourseMediaLibrary(), let course = try? library.record(id), let name = course.filename else { return nil }
    let file = library.folder(course.id).appendingPathComponent(name)
    return FileManager.default.fileExists(atPath: file.path) ? file : nil
  }

  func directMediaLink(for id: String) -> URL? {
    guard let library = try? CourseMediaLibrary(), let course = try? library.record(id),
          course.verifiedDirectVideo == true else { return nil }
    return course.url
  }

  @MainActor @discardableResult
  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) -> Bool {
    let args = call.arguments as? [String: Any] ?? [:]
    do {
      switch call.method {
      case "listUserCourses":
        let library = try CourseMediaLibrary()
        result(reply("ok", "", ["courses": try library.list().map(library.fields)]))
      case "importVideo":
        chooseFile(result: result)
      case "captureVideo":
        capture(result: result)
      case "addLink":
        guard let raw = args["url"] as? String, let link = CourseMediaLibrary.webLink(raw) else {
          result(reply("error", "请输入完整的 http 或 https 链接。")); return true
        }
        result(try CourseMediaLibrary().addLink(link).response)
      case "setUserFavorite", "removeUserCourse":
        let library = try CourseMediaLibrary()
        var course = try library.record(args["id"] as? String)
        if call.method == "setUserFavorite" {
          guard let favorite = args["favorite"] as? Bool else { result(reply("error", "缺少收藏状态。")); return true }
          course.favorite = favorite
          try library.save(course, in: library.folder(course.id))
          result(reply("ok", "", ["course": library.fields(course)]))
        } else {
          course.removed = true
          try library.save(course, in: library.folder(course.id))
          result(reply("ok", "已从我的跟练移除", ["id": course.id.uuidString]))
        }
      case "playUserCourse":
        let course = try CourseMediaLibrary().record(args["id"] as? String)
        play(course, result: result)
      default: return false
      }
    } catch {
      result(reply("error", (error as? MediaIssue)?.localizedDescription ?? "无法读取或保存本机课程，请重试。"))
    }
    return true
  }

  @MainActor private var presenter: UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
    var current = scene?.keyWindow?.rootViewController
    while let next = current?.presentedViewController { current = next }
    return current
  }

  @MainActor private func showPicker(_ picker: UIViewController, result: @escaping FlutterResult) {
    guard pickerResult == nil, let host = presenter, !host.isBeingDismissed else {
      result(reply("unavailable", "请关闭当前窗口后重试。")); return
    }
    pickerResult = result
    host.present(picker, animated: true)
    picker.presentationController?.delegate = self
  }

  @MainActor private func chooseFile(result: @escaping FlutterResult) {
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.movie], asCopy: true)
    picker.allowsMultipleSelection = false
    picker.delegate = self
    showPicker(picker, result: result)
  }

  @MainActor private func capture(result: @escaping FlutterResult) {
    guard UIImagePickerController.isSourceTypeAvailable(.camera),
          UIImagePickerController.availableMediaTypes(for: .camera)?.contains(UTType.movie.identifier) == true else {
      result(reply("unavailable", "这台设备没有可用于拍摄课程的相机，可以选择已有视频。")); return
    }
    guard ![.denied, .restricted].contains(AVCaptureDevice.authorizationStatus(for: .video)) else {
      result(reply("unavailable", "请在系统设置中允许使用相机。")); return
    }
    withAudio(result: result) {
      let picker = UIImagePickerController()
      picker.sourceType = .camera
      picker.mediaTypes = [UTType.movie.identifier]
      picker.cameraCaptureMode = .video
      picker.videoQuality = .typeHigh
      picker.delegate = self
      self.showPicker(picker, result: result)
    }
  }

  @MainActor private func takePickerResult() -> FlutterResult? {
    defer { pickerResult = nil }
    return pickerResult
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    takePickerResult()?(reply("cancelled", "已取消选择"))
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    takePickerResult()?(reply("cancelled", "已取消"))
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let result = takePickerResult() else { return }
    guard let url = urls.first else { result(reply("cancelled", "已取消选择")); return }
    importMovie(url, kind: "file", title: url.deletingPathExtension().lastPathComponent, result: result)
  }

  func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
    let result = takePickerResult()
    picker.dismiss(animated: true) { result?(reply("cancelled", "已取消拍摄")) }
  }

  func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
    let result = takePickerResult()
    let url = info[.mediaURL] as? URL
    picker.dismiss(animated: true)
    guard let result else { return }
    guard let url else { result(reply("error", "没有收到拍摄的视频，请重试。")); return }
    let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .short, timeStyle: .short)
    importMovie(url, kind: "capture", title: "拍摄课程 " + stamp, result: result)
  }

  @MainActor private func importMovie(_ url: URL, kind: String, title: String, result: @escaping FlutterResult) {
    let course = UserCourseRecord(id: UUID(), title: title, kind: kind, createdAt: Date())
    // A second selection can finish while the first file is copying. Complete imports in selection order.
    let previous = importTask
    importTask = Task {
      await previous?.value
      do {
        let imported = try await Task.detached(priority: .userInitiated) {
          try await CourseMediaLibrary().copyMovie(url, course: course)
        }.value
        result(imported.response)
      } catch {
        result(reply("error", (error as? MediaIssue)?.localizedDescription ?? "未能导入视频，请检查可用空间并重试。"))
      }
    }
  }

  @MainActor private func withAudio(result: @escaping FlutterResult, action: @escaping @MainActor () -> Void) {
    guard let prepareAudio else { action(); return }
    prepareAudio { value in
      DispatchQueue.main.async {
        guard value["status"] as? String == "ok" else { result(value); return }
        guard UIApplication.shared.applicationState == .active else { result(reply("cancelled", "已取消")); return }
        action()
      }
    }
  }

  @MainActor func cancelPendingPlayback() {
    playbackTicket += 1
    remotePlaybackTask?.cancel()
    remotePlaybackTask = nil
  }

  @MainActor private func play(_ course: UserCourseRecord, result: @escaping FlutterResult) {
    cancelPendingPlayback()
    let ticket = playbackTicket
    if let link = course.url {
      remotePlaybackTask = Task {
        let asset = await CourseMediaLibrary.playableRemoteVideo(link)
        guard !Task.isCancelled, UIApplication.shared.applicationState == .active else {
          result(reply("cancelled", "已取消播放")); return
        }
        // Use the latest metadata so a favorite changed during the probe is retained.
        if let library = try? CourseMediaLibrary(), var latest = try? library.record(course.id.uuidString),
           latest.verifiedDirectVideo != (asset != nil) {
          latest.verifiedDirectVideo = asset != nil
          try? library.save(latest, in: library.folder(course.id))
        }
        if let asset {
          presentPlayer(for: asset, source: link, ticket: ticket, result: result)
        } else {
          UIApplication.shared.open(link) { opened in
            result(reply(opened ? "ok" : "unavailable", opened ? "已打开来源网页" : "无法打开来源网页。"))
          }
        }
      }
      return
    }
    guard let url = localVideoURL(for: course.id.uuidString) else {
      result(reply("unavailable", "找不到本机视频，请重新导入。")); return
    }
    presentPlayer(for: AVURLAsset(url: url), source: nil, ticket: ticket, result: result)
  }

  @MainActor private func presentPlayer(for asset: AVURLAsset, source: URL?, ticket: Int, result: @escaping FlutterResult) {
    withAudio(result: result) {
      guard self.playbackTicket == ticket else { result(reply("cancelled", "已取消播放")); return }
      guard let host = self.presenter, !host.isBeingDismissed else { result(reply("unavailable", "请关闭当前窗口后重试。")); return }
      let controller = AVPlayerViewController()
      controller.allowsPictureInPicturePlayback = false
      controller.modalPresentationStyle = .fullScreen
      let item = AVPlayerItem(asset: asset)
      controller.player = AVPlayer(playerItem: item)
      host.present(controller, animated: true) { [controller] in
        guard self.playbackTicket == ticket, UIApplication.shared.applicationState == .active else {
          controller.dismiss(animated: false)
          result(reply("cancelled", "已取消播放")); return
        }
        self.playbackObservation = item.observe(\.status, options: [.initial, .new]) { [weak controller] item, _ in
          guard item.status == .failed else { return }
          DispatchQueue.main.async {
            guard let controller, controller.viewIfLoaded?.window != nil, controller.presentedViewController == nil else { return }
            let alert = UIAlertController(title: "无法播放这个视频", message: source == nil ? "请检查文件后重新导入。" : "可以前往来源网页继续查看。", preferredStyle: .alert)
            if let source {
              alert.addAction(UIAlertAction(title: "打开原链接", style: .default) { _ in
                controller.presentingViewController?.dismiss(animated: true) { UIApplication.shared.open(source) }
              })
            }
            alert.addAction(UIAlertAction(title: "关闭", style: .cancel) { _ in controller.presentingViewController?.dismiss(animated: true) })
            controller.present(alert, animated: true)
          }
        }
        controller.player?.play()
        result(reply("ok", "已打开播放器"))
      }
    }
  }
}
