import Foundation
let good=Data(#"{"base_resp":{"status_code":0},"data":{"audio":"ff00a1"}}"#.utf8)
precondition(decodeCloudAudio(good,mime:"application/json")==Data([255,0,161]))
for invalid in [#"{"base_resp":{"status_code":1},"data":{"audio":"ff00"}}"#,#"{"base_resp":{"status_code":0},"data":{"audio":"ff0"}}"#,#"{"base_resp":{"status_code":0},"data":{"audio":"zz00"}}"#] {precondition(decodeCloudAudio(Data(invalid.utf8),mime:"application/json")==nil)}
precondition(decodeCloudAudio(Data([1,2,3]),mime:"audio/mpeg")==Data([1,2,3]))
precondition(decodeCloudAudio(Data([1,2]),mime:"text/html")==nil)
print("PASS native cloud JSON decoding, provider failure, malformed hex, binary fixture")
