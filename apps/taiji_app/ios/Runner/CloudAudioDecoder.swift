import Foundation

// Boundary validation runs on URLSession's callback queue, never on the UI queue.
func decodeCloudAudio(_ bytes:Data,mime:String?)->Data? {
  if mime=="audio/mpeg" {return !bytes.isEmpty && bytes.count<=8_000_000 ? bytes:nil}
  guard mime=="application/json",bytes.count<=16_100_000,
        let json=(try? JSONSerialization.jsonObject(with:bytes)) as? [String:Any],
        let base=json["base_resp"] as? [String:Any],base["status_code"] as? Int==0,
        let data=json["data"] as? [String:Any],let hex=data["audio"] as? String else{return nil}
  let utf8=Array(hex.utf8)
  guard !utf8.isEmpty,utf8.count%2==0,utf8.count<=16_000_000 else{return nil}
  func nibble(_ c:UInt8)->UInt8? {if c>=48 && c<=57{return c-48};if c>=65 && c<=70{return c-55};if c>=97 && c<=102{return c-87};return nil}
  var result=Data(capacity:utf8.count/2)
  for i in stride(from:0,to:utf8.count,by:2){guard let high=nibble(utf8[i]),let low=nibble(utf8[i+1]) else{return nil};result.append(high*16+low)}
  return result
}
