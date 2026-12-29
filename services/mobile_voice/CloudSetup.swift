import AppKit
import CoreImage
import Foundation
import Security
import Darwin

let app=NSApplication.shared
app.setActivationPolicy(.regular)
let menu=NSMenu(), appItem=NSMenuItem(), appMenu=NSMenu(), editItem=NSMenuItem(), edit=NSMenu(title:"编辑")
appMenu.addItem(withTitle:"退出",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q");appItem.submenu=appMenu;menu.addItem(appItem)
edit.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v");edit.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a");editItem.submenu=edit;menu.addItem(editItem);app.mainMenu=menu;app.finishLaunching()
let folder=Bundle.main.bundleURL.pathExtension=="app" ? Bundle.main.bundleURL.deletingLastPathComponent() : URL(fileURLWithPath:CommandLine.arguments[0]).deletingLastPathComponent()
func alert(_ title:String,_ message:String){let a=NSAlert();a.messageText=title;a.informativeText=message;a.runModal()}
guard let configData=try? Data(contentsOf:folder.appendingPathComponent("deployment.json")),
      let config=(try? JSONSerialization.jsonObject(with:configData)) as? [String:String],
      let endpoint=config["base_url"],let base=URL(string:endpoint),base.scheme=="https",base.host?.hasSuffix(".workers.dev")==true,
      let cli=config["wrangler_binary"] else {alert("云语音服务尚未部署","先完成Cloudflare登录和免费Worker部署，再打开此连接器。当前未请求或发送任何密钥。");exit(0)}
let node=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/node")
let service="com.taiji.cloud-voice-pairing",account="device-token"
func saveToken(_ token:String)->Bool {
  let query:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account]
  let status=SecItemUpdate(query as CFDictionary,[kSecValueData as String:Data(token.utf8)] as CFDictionary)
  if status==errSecSuccess {return true};guard status==errSecItemNotFound else{return false}
  var item=query;item[kSecValueData as String]=Data(token.utf8);return SecItemAdd(item as CFDictionary,nil)==errSecSuccess
}
func readToken()->String? {
  let query:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account,kSecReturnData as String:true,kSecMatchLimit as String:kSecMatchLimitOne]
  var value:CFTypeRef?;guard SecItemCopyMatching(query as CFDictionary,&value)==errSecSuccess,let data=value as? Data else{return nil};return String(data:data,encoding:.utf8)
}
func portIsClosed()->Bool {
  let fd=socket(AF_INET,SOCK_STREAM,0);guard fd>=0 else{return false};defer{close(fd)}
  var addr=sockaddr_in();addr.sin_len=UInt8(MemoryLayout<sockaddr_in>.size);addr.sin_family=sa_family_t(AF_INET);addr.sin_port=UInt16(8766).bigEndian;addr.sin_addr.s_addr=inet_addr("127.0.0.1")
  let status=withUnsafePointer(to:&addr){$0.withMemoryRebound(to:sockaddr.self,capacity:1){connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))}}
  return status != 0 && errno==ECONNREFUSED
}
var deviceToken:String?
if CommandLine.arguments.contains("--show-pairing") {deviceToken=readToken()}
else {
  let prompt=NSAlert();prompt.messageText="连接手机 MiniMax 语音"
  prompt.informativeText="将国内官方普通API密钥保存到你自己的Cloudflare Worker加密Secret，仅供服务端访问MiniMax，不写入App、源码、日志或本机文件。\n会先关闭并停用旧Mac中转，保留历史用量。你已取消App累计试听金额上限，后续按MiniMax账户实际用量计费，不自动充值。若云配置失败可重试，同一服务记录不会重置。Cloudflare免费服务可能经过境外；健康库和相机画面不上传。\n上传目标：\(base.host ?? "")"
  prompt.addButton(withTitle:"保存到Cloudflare并显示配对码");prompt.addButton(withTitle:"取消")
  let field=NSSecureTextField(frame:NSRect(x:0,y:0,width:430,height:28));field.placeholderString="MiniMax API密钥（⌘V粘贴）";prompt.accessoryView=field;prompt.window.initialFirstResponder=field
  app.activate(ignoringOtherApps:true)
  guard prompt.runModal() == .alertFirstButtonReturn,!field.stringValue.isEmpty else {exit(0)}
  for running in NSRunningApplication.runningApplications(withBundleIdentifier:"com.taiji.minimax-local-relay"){running.terminate()}
  for _ in 0..<20 {if portIsClosed(){break};Thread.sleep(forTimeInterval:0.1)}
  guard portIsClosed() else {field.stringValue="";alert("旧中转尚未关闭","请先关闭太极语音连接窗口，再重试。未上传密钥，未增加预算。");exit(1)}
  // The shared ledger transfers ownership under a cross-process lock before
  // any cloud allocation. A failed upload can retry only the same destination.
  let budgetCommand=Process(),budgetOutput=Pipe()
  budgetCommand.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
  budgetCommand.arguments=[folder.deletingLastPathComponent().appendingPathComponent("minimax_tts/relay.py").path,"--transfer-budget",endpoint]
  budgetCommand.standardInput=FileHandle.nullDevice;budgetCommand.standardOutput=budgetOutput;budgetCommand.standardError=FileHandle.nullDevice
  var transferredCap:Int?
  do {try budgetCommand.run();let output=budgetOutput.fileHandleForReading.readDataToEndOfFile();budgetCommand.waitUntilExit();if budgetCommand.terminationStatus==0 {transferredCap=Int(String(data:output,encoding:.utf8)?.trimmingCharacters(in:.whitespacesAndNewlines) ?? "")}}
  catch {}
  guard let cap=transferredCap else {field.stringValue="";alert("预算转移未完成","未上传密钥。这笔预算可能已属于其他服务，或账本不可用；不会重复分配。请先核对。");exit(1)}
  var random=[UInt8](repeating:0,count:32);guard SecRandomCopyBytes(kSecRandomDefault,random.count,&random)==errSecSuccess else {field.stringValue="";exit(1)}
  let token=random.map{String(format:"%02x",$0)}.joined()
  let secrets:[String:String]=["MINIMAX_API_KEY":field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines),"DEVICE_TOKEN":token,"TEST_CAP_NANOY":String(cap)]
  field.stringValue=""
  let child=Process(),pipe=Pipe();child.executableURL=node;child.arguments=[cli,"secret","bulk","--config",folder.appendingPathComponent("wrangler.jsonc").path]
  child.currentDirectoryURL=folder;child.standardInput=pipe;child.standardOutput=FileHandle.nullDevice;child.standardError=FileHandle.nullDevice
  var environment=ProcessInfo.processInfo.environment;environment["WRANGLER_SEND_METRICS"]="false";child.environment=environment
  do {try child.run();try pipe.fileHandleForWriting.write(contentsOf:JSONSerialization.data(withJSONObject:secrets));try pipe.fileHandleForWriting.close();child.waitUntilExit()}
  catch {alert("服务配置未完成","密钥没有写入本机文件。请检查Cloudflare部署授权后重试。");exit(1)}
  guard child.terminationStatus==0,saveToken(token) else {alert("配置或配对保存未完成","没有发起MiniMax试听。请检查云端状态后重试；重试不会重置累计预算。");exit(1)}
  deviceToken=token
}
guard let deviceToken else {alert("没有已保存的配对","请先用安全输入方式完成服务配置。");exit(1)}
var parts=URLComponents();parts.scheme="taiji";parts.host="voice";parts.queryItems=[URLQueryItem(name:"server",value:endpoint),URLQueryItem(name:"token",value:deviceToken)]
let filter=CIFilter(name:"CIQRCodeGenerator")!;filter.setValue(Data(parts.url!.absoluteString.utf8),forKey:"inputMessage");filter.setValue("M",forKey:"inputCorrectionLevel")
let output=filter.outputImage!,scaled=output.transformed(by:CGAffineTransform(scaleX:6,y:6));let cg=CIContext().createCGImage(scaled,from:scaled.extent)!
let view=NSImageView(frame:NSRect(x:0,y:0,width:380,height:380));view.image=NSImage(cgImage:cg,size:NSSize(width:380,height:380));view.imageScaling = .scaleProportionallyUpOrDown
let ready=NSAlert();ready.messageText="个人手机语音配对";ready.informativeText="手机安装本次候选版后，用iPhone系统相机扫描，再在App内核对服务地址并确认连接。\n二维码含个人配对凭据，只在此窗口显示；不要截图、转发或发到聊天。这里只证明配置上传完成，尚未验证MiniMax实际试听。\n关闭后可用“重新显示配对码”入口读取本机钥匙串，不需要再次输入MiniMax密钥。";ready.accessoryView=view;ready.addButton(withTitle:"关闭窗口");ready.runModal()
