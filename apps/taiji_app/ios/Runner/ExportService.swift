import UIKit

final class ExportService {
  private weak var sheet: UIActivityViewController?
  private var completion: (([String: Any]) -> Void)?
  private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TaijiExports", isDirectory:true)
  init() { try? removeCache() }
  func export(format: String, payload: [String: Any], from presenter: UIViewController?, completion: @escaping ([String: Any]) -> Void) {
    guard self.completion == nil else { completion(reply("error","已有导出正在处理")); return }
    guard let presenter = presenter, presenter.presentedViewController == nil,
          presenter.viewIfLoaded?.window != nil else { completion(reply("unavailable","当前无法打开系统分享，请回到应用重试")); return }
    do {
      let data = try ExportFormatter.render(format:format,payload:payload)
      try FileManager.default.createDirectory(at:directory, withIntermediateDirectories:true, attributes:[.protectionKey:FileProtectionType.complete])
      var excluded = directory
      var values = URLResourceValues(); values.isExcludedFromBackup = true
      try excluded.setResourceValues(values)
      let ext = format == "daily_csv" ? "csv" : format
      let url = directory.appendingPathComponent("taiji-\(UUID().uuidString).\(ext)")
      try data.write(to:url, options:[.atomic,.completeFileProtection])
      try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete], ofItemAtPath:url.path)
      let activity = UIActivityViewController(activityItems:[url], applicationActivities:nil)
      activity.popoverPresentationController?.sourceView = presenter.view
      activity.popoverPresentationController?.sourceRect = CGRect(x:presenter.view.bounds.midX,y:presenter.view.bounds.midY,width:1,height:1)
      self.completion = completion; sheet = activity
      activity.completionWithItemsHandler = { [weak self, weak activity] _, completed, _, error in
        guard let self = self, let activity = activity, self.sheet === activity else { return }
        self.finish(error != nil ? "error" : (completed ? "ok" : "cancelled"), error != nil ? "系统导出失败" : (completed ? "系统已完成导出" : "已取消导出"))
      }
      presenter.present(activity,animated:true)
    } catch { try? removeCache(); completion(reply("error","导出文件创建失败")) }
  }
  private func finish(_ status: String, _ message: String) {
    let callback = completion; completion = nil; sheet = nil
    do { try removeCache() } catch { callback?(reply("error","系统操作已结束，但临时文件清理失败；请重启应用重试清理")); return }
    callback?(reply(status,message))
  }
  func clear() throws {
    sheet?.completionWithItemsHandler = nil
    sheet?.dismiss(animated:false)
    let callback = completion; completion = nil; sheet = nil
    do { try removeCache() }
    catch { callback?(reply("error","临时导出清理失败")); throw error }
    callback?(reply("cancelled","本地清理已取消此次导出"))
  }
  private func removeCache() throws {
    if FileManager.default.fileExists(atPath:directory.path) { try FileManager.default.removeItem(at:directory) }
  }
}
