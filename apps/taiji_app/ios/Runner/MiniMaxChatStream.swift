import Flutter
import Foundation

final class MiniMaxChatStream: NSObject, FlutterStreamHandler {
  private var sink: FlutterEventSink?
  private var task: Task<Void,Never>?
  private var generation=0
  private var completion: FlutterResult?
  private lazy var session:URLSession = {
    let configuration=URLSessionConfiguration.ephemeral
    configuration.urlCache=nil
    configuration.httpShouldSetCookies=false
    configuration.timeoutIntervalForRequest=30
    configuration.timeoutIntervalForResource=35
    return URLSession(configuration:configuration)
  }()
  func onListen(withArguments arguments:Any?,eventSink events:@escaping FlutterEventSink) -> FlutterError? {sink=events;return nil}
  func onCancel(withArguments arguments:Any?) -> FlutterError? {sink=nil;cancel();return nil}
  func cancel() {
    generation += 1
    task?.cancel();task=nil
    let callback=completion;completion=nil
    callback?(reply("cancelled","已取消联网回复"))
  }
  private func finish(_ value:[String:Any],generation:Int) {
    guard generation == self.generation else {return}
    task=nil
    let callback=completion;completion=nil
    callback?(value)
  }
  func start(_ request:URLRequest,id:String,completion:@escaping FlutterResult) {
    cancel()
    self.completion=completion
    let token=generation
    task=Task { @MainActor [weak self] in
      guard let self else {return}
      do {
        let (bytes,response)=try await self.session.bytes(for:request)
        guard let http=response as? HTTPURLResponse,http.statusCode == 200 else {
          let status=(response as? HTTPURLResponse)?.statusCode
          self.finish(reply("error",status == 401 ? "MiniMax 密钥验证失败，请检查密钥。":status == 429 ? "请求太快，请稍等后重试。":"MiniMax 暂不可用，请稍后重试。"),generation:token)
          return
        }
        var message=MiniMaxChatText()
        for try await line in bytes.lines {
          guard token == self.generation,!Task.isCancelled else {return}
          if let fragment=try message.consume(line) {self.sink?(["id":id,"text":fragment])}
          if message.finished {break}
        }
        guard message.finished,!message.text.isEmpty else {throw MiniMaxChatStreamError.incomplete}
        self.finish(reply("ok","",["text":message.text]),generation:token)
      } catch {
        let message:String
        if case MiniMaxChatStreamError.provider(1008)=error {message="MiniMax 额度不足，请检查账户余额。"}
        else if case MiniMaxChatStreamError.provider(1004)=error {message="MiniMax 密钥验证失败，请检查密钥。"}
        else {message="联网回复未完成，请检查网络后重试。"}
        self.finish(reply("error",message),generation:token)
      }
    }
  }
}
