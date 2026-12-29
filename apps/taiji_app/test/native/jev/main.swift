import Foundation

final class StubProtocol: URLProtocol {
  static var status = 200
  static var seen: URLRequest?
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    Self.seen=request
    let response=HTTPURLResponse(url:request.url!,statusCode:Self.status,httpVersion:nil,headerFields:nil)!
    client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
    client?.urlProtocol(self,didLoad:Data("{\"model\":\"jev-1.13.0\",\"answers\":{}}".utf8))
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
func check(_ value: Bool, _ message: String) { if !value { fatalError(message) } }
let config=URLSessionConfiguration.ephemeral
config.protocolClasses=[StubProtocol.self]
let client=JevHTTPClient(session:URLSession(configuration:config))
let payload:[String:Any]=["model":"jev-latest","state":["sleep_minutes":480],"questions":["sleep":["type":"choice"]]]
let done=DispatchSemaphore(value:0)
var success=false
client.evaluate(payload:payload,key:"unit-test-key") { result in
 if case .success(let body)=result {success=body["model"] as? String == "jev-1.13.0"}
 done.signal()
}
check(done.wait(timeout:.now()+5) == .success,"request timed out")
check(success,"valid JSON response")
check(StubProtocol.seen?.url?.absoluteString == "https://api.typesafe.ai/v1/systemone","official endpoint")
check(StubProtocol.seen?.httpMethod == "POST","POST method")
check(StubProtocol.seen?.value(forHTTPHeaderField:"Authorization") == "Bearer unit-test-key","bearer auth")
StubProtocol.status=401
let denied=DispatchSemaphore(value:0)
var rejected=false
client.evaluate(payload:payload,key:"unit-test-key") { result in
 if case .failure(.unauthorized)=result {rejected=true}
 denied.signal()
}
check(denied.wait(timeout:.now()+5) == .success && rejected,"authentication errors must be reported")
print("PASS Jev official request and offline error handling")
