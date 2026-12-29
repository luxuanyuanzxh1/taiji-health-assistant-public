import AppKit
import Foundation

final class LauncherDelegate: NSObject, NSApplicationDelegate {
  var child: Process?
  func applicationWillTerminate(_ notification: Notification) {
    if let child = child, child.isRunning { child.terminate() }
  }
}
let app = NSApplication.shared
let delegate = LauncherDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
let mainMenu = NSMenu()
let appMenuItem = NSMenuItem()
let appMenu = NSMenu()
appMenu.addItem(withTitle: "退出太极语音连接", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
appMenuItem.submenu = appMenu
mainMenu.addItem(appMenuItem)
let editMenuItem = NSMenuItem()
let editMenu = NSMenu(title: "编辑")
editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
editMenuItem.submenu = editMenu
mainMenu.addItem(editMenuItem)
app.mainMenu = mainMenu
app.finishLaunching()
let folder = Bundle.main.bundleURL.pathExtension == "app"
  ? Bundle.main.bundleURL.deletingLastPathComponent()
  : URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
let relay = folder.appendingPathComponent("relay.py")
guard FileManager.default.fileExists(atPath: relay.path) else { exit(1) }

if let data = try? Data(contentsOf:folder.appendingPathComponent("state/budget.json")),
   let state = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any], state["owner"] as? String == "cloud" {
  let migrated=NSAlert();migrated.messageText="试听预算已迁移至手机云服务";migrated.informativeText="旧本机中转不再启动计费。可以使用系统朗读；若云连接未完成，请重试手机语音连接器，重试不会重置预算。";migrated.runModal();exit(0)
}
let prompt = NSAlert()
prompt.messageText = "连接 MiniMax 温柔语音"
prompt.informativeText = "请在这里输入国内官方普通 API 密钥。密钥只进入本机中转内存，不保存到文件或 App。\n仅用于这台 Mac 的模拟器，累计试听上限不超过 1 元已有余额，不会充值。"
prompt.addButton(withTitle: "启动语音中转")
prompt.addButton(withTitle: "取消")
let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 420, height: 26))
field.placeholderString = "MiniMax API 密钥（支持 ⌘V 粘贴）"
prompt.accessoryView = field
prompt.window.initialFirstResponder = field
app.activate(ignoringOtherApps: true)
guard prompt.runModal() == .alertFirstButtonReturn, !field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { exit(0) }

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
process.arguments = [relay.path]
let input = Pipe()
process.standardInput = input
process.standardOutput = FileHandle.nullDevice
process.standardError = FileHandle.nullDevice
do {
  try process.run()
  delegate.child = process
  let credential = Data((field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) + "\n").utf8)
  field.stringValue = ""
  try input.fileHandleForWriting.write(contentsOf: credential)
  try input.fileHandleForWriting.close()
} catch { field.stringValue = ""; exit(1) }

// This is a local readiness check; it never sends a provider request.
Thread.sleep(forTimeInterval: 0.6)
guard process.isRunning else {
  let failure = NSAlert()
  failure.messageText = "语音中转未启动"
  failure.informativeText = "请检查本机端口是否已占用、预算记录是否可用。密钥没有保存，也没有发起试听请求。"
  failure.runModal()
  exit(1)
}
let ready = NSAlert()
ready.messageText = "本机语音中转正在运行"
ready.informativeText = "请保持此窗口，回到 iPhone 模拟器的陪伴页，选择“温柔声音（联网）”并试听。\n这只是本机中转已启动，尚未验证 MiniMax 密钥或语音额度。关闭后密钥失效；累计预算不会重置。"
ready.addButton(withTitle: "停止中转并关闭")
ready.runModal()
if process.isRunning { process.terminate(); process.waitUntilExit() }
