import Foundation
import Security
import UIKit

final class CloudVoiceConnection {
  private let pairing=PairingIntent()
  static let shared = CloudVoiceConnection()
  private let service="com.taiji.mobile-voice", account="device-token-v1"
  private let directAccount="minimax-api-key-v1"
  private var keychainStatus: OSStatus = errSecSuccess
  var baseURL:URL? {
    guard let raw=Bundle.main.object(forInfoDictionaryKey:"TaijiVoiceBaseURL") as? String,
          let url=URL(string:raw),url.scheme=="https",let host=url.host,host.hasSuffix(".workers.dev"),url.user==nil,url.password==nil,url.query==nil else {return nil}
    return url
  }
  private var token:String? {
    let query:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account,kSecReturnData as String:true,kSecMatchLimit as String:kSecMatchLimitOne]
    var value:CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary,&value)==errSecSuccess,let data=value as? Data else {return nil}
    return String(data:data,encoding:.utf8)
  }
  private var directKey:String? {
    let query:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:directAccount,kSecReturnData as String:true,kSecMatchLimit as String:kSecMatchLimitOne]
    var value:CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary,&value)==errSecSuccess,let data=value as? Data else{return nil}
    return String(data:data,encoding:.utf8)
  }
  var connected:Bool {directKey != nil}
  var canSpeak:Bool {
    return connected
  }
  func request(path:String)->URLRequest? {
    if let key=directKey,let route=["v1/tts":"v1/t2a_v2","v1/asr":"v1/speech_to_text","v1/chat":"v1/chat/completions"][path],let url=URL(string:"https://api.minimax.cn/\(route)") {
      var request=URLRequest(url:url);request.httpMethod="POST";request.timeoutInterval=30
      request.setValue("Bearer \(key)",forHTTPHeaderField:"Authorization");return request
    }
    return nil
  }
  func configureDirect(from root:UIViewController,completion:@escaping ([String:Any])->Void) {
    let alert=UIAlertController(title:"连接 MiniMax",message:"输入 MiniMax 国内平台普通 API 密钥；密钥仅保存在本机钥匙串。",preferredStyle:.alert)
    alert.addTextField { $0.isSecureTextEntry=true; $0.autocorrectionType = .no; $0.autocapitalizationType = .none }
    alert.addAction(UIAlertAction(title:"取消",style:.cancel){_ in completion(reply("cancelled","已取消"))})
    alert.addAction(UIAlertAction(title:"保存",style:.default){_ in
      let value=alert.textFields?.first?.text?.trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
      guard !value.isEmpty else {completion(reply("error","密钥不能为空"));return}
      let query:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:self.service,kSecAttrAccount as String:self.directAccount]
      let attrs:[String:Any]=[kSecValueData as String:Data(value.utf8),kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
      let updated=SecItemUpdate(query as CFDictionary,attrs as CFDictionary)
      let status=updated == errSecItemNotFound ? SecItemAdd(query.merging(attrs){_,new in new} as CFDictionary,nil) : updated
      if status == errSecSuccess {NotificationCenter.default.post(name:Notification.Name("TaijiVoiceConnectionChanged"),object:nil)}
      completion(reply(status == errSecSuccess ? "ok":"error", status == errSecSuccess ? "已保存，实际连接需首次使用时验证。":"保存失败，请解锁后重试。"))
    })
    root.present(alert,animated:true)
  }
  func disconnect()->Bool {
    pairing.invalidate()
    let status=SecItemDelete([kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:directAccount] as CFDictionary)
    NotificationCenter.default.post(name:Notification.Name("TaijiVoiceConnectionChanged"),object:nil)
    return status==errSecSuccess || status==errSecItemNotFound
  }
  private func saveToken(_ value:String)->Bool {
    let query:[String:Any]=[kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account]
    let attributes:[String:Any]=[kSecValueData as String:Data(value.utf8),kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
    let updated=SecItemUpdate(query as CFDictionary,attributes as CFDictionary)
    keychainStatus=updated
    if updated==errSecSuccess {return true}
    guard updated==errSecItemNotFound else{return false}
    keychainStatus=SecItemAdd(query.merging(attributes){_,new in new} as CFDictionary,nil)
    return keychainStatus==errSecSuccess
  }
  #if targetEnvironment(simulator)
  func acceptSimulatorPairingURL(_ url: URL) -> Bool {
    guard url.scheme == "taiji", url.host == "simulator-pair",
          let parts = URLComponents(url:url,resolvingAgainstBaseURL:false),
          let items = parts.queryItems, items.count == 1, items[0].name == "port",
          let portText = items[0].value, let port = Int(portText),
          (1024...65535).contains(port) else { return false }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.5) {
      let root=UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.flatMap{$0.windows}.first{$0.isKeyWindow}?.rootViewController
      guard let root,root.presentedViewController==nil else{return}
      let alert=UIAlertController(title:"连接模拟器云服务",message:"输入 Mac 上配对窗口显示的八位数字。",preferredStyle:.alert)
      alert.addTextField { $0.keyboardType = .numberPad; $0.isSecureTextEntry = true }
      alert.addAction(UIAlertAction(title:"取消",style:.cancel))
      alert.addAction(UIAlertAction(title:"继续",style:.default){_ in
        guard let code=alert.textFields?.first?.text, code.count==8, code.allSatisfy({$0.isNumber}),
              let target=URL(string:"http://127.0.0.1:\(port)/pair") else { return }
        var request=URLRequest(url:target);request.httpMethod="POST";request.timeoutInterval=10
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        request.httpBody=try? JSONSerialization.data(withJSONObject:["code":code])
        URLSession(configuration:.ephemeral).dataTask(with:request){data,response,error in
          guard error==nil,(response as? HTTPURLResponse)?.statusCode==200,
                let data,let body=(try? JSONSerialization.jsonObject(with:data)) as? [String:String],
                let token=body["token"],let base=self.baseURL else { return }
          var link=URLComponents();link.scheme="taiji";link.host="voice"
          link.queryItems=[URLQueryItem(name:"server",value:base.absoluteString),URLQueryItem(name:"token",value:token)]
          if let pairingURL=link.url { _ = self.acceptPairingURL(pairingURL) }
        }.resume()
      })
      root.present(alert,animated:true)
    }
    return true
  }
  #endif
  func acceptPairingURL(_ url:URL) -> Bool {
    guard url.scheme=="taiji",url.host=="voice",let baseURL,
          let parts=URLComponents(url:url,resolvingAgainstBaseURL:false),
          let items=parts.queryItems,items.count==2,
          let supplied=items.first(where:{$0.name=="server"})?.value,supplied==baseURL.absoluteString,
          let secret=items.first(where:{$0.name=="token"})?.value,secret.count==64,secret.allSatisfy({$0.isHexDigit}) else {return false}
    DispatchQueue.main.asyncAfter(deadline:.now()+0.5) {
      let root=UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.flatMap{$0.windows}.first{$0.isKeyWindow}?.rootViewController
      guard let root,root.presentedViewController==nil else {return}
      let prompt=UIAlertController(title:"连接个人语音服务",message:"目标：\(baseURL.host ?? "")\n确认这是你的Cloudflare服务后再连接。主动朗读的文字和确认转写的录音会经Cloudflare（可能经过境外）转给MiniMax国内官方。健康库和相机画面不上传。配对凭据仅存本机钥匙串。",preferredStyle:.alert)
      prompt.addAction(UIAlertAction(title:"取消",style:.cancel))
      prompt.addAction(UIAlertAction(title:"确认连接",style:.default){_ in
        self.pairing.connect(verify:{ complete in
          var probe=URLRequest(url:baseURL.appendingPathComponent("v1/session"));probe.timeoutInterval=15
          probe.setValue("Bearer \(secret)",forHTTPHeaderField:"Authorization")
          URLSession(configuration:.ephemeral).dataTask(with:probe){data,response,error in
            let body=data.flatMap{try? JSONSerialization.jsonObject(with:$0)} as? [String:Any]
            let verified=error==nil && (response as? HTTPURLResponse)?.statusCode==200 && body?["status"] as? String=="verified"
            DispatchQueue.main.async {complete(verified,body?["configured"] as? Bool == true)}
          }.resume()
        },save:{self.saveToken(secret)},completion:{outcome in
          guard outcome != .cancelled else{return}
          let saved=outcome == .saved
          if saved {NotificationCenter.default.post(name:Notification.Name("TaijiVoiceConnectionChanged"),object:nil)}
          let message:String
          switch outcome {
          case .saved:message="服务已确认配对凭据并配置上游密钥，已存本机钥匙串；尚未验证MiniMax余额或实际语音。回到陪伴页主动试听，不会自动发送内容。"
          case .saveFailed:message="本机钥匙串保存失败（\(self.keychainStatus)），原配对保留，请解锁后重试。"
          case .unconfigured:message="配对码有效，但服务尚未配置MiniMax密钥。原配对保留，请先完成服务配置。"
          default:message="服务未确认此配对码，原配对保留。请检查网络和服务配对码。"
          }
          guard root.presentedViewController==nil else{return}
          let done=UIAlertController(title:saved ? "服务已验证并配对":"配对未完成",message:message,preferredStyle:.alert)
          done.addAction(UIAlertAction(title:"知道了",style:.default));root.present(done,animated:true)
        })

      })
      root.present(prompt,animated:true)
    }
    return true
  }
}
