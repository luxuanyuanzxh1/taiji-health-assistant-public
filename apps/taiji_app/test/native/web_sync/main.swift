import Foundation

func check(_ value:Bool,_ message:String){if !value{fatalError(message)}}
let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer{try? FileManager.default.removeItem(at:root)}
let store=try LocalStore(directoryURL:root)
try store.save(mode:"healthkit",payload:["sessions":[["id":"phone-1"]]])
let expected=try store.load(mode:"healthkit")!
try store.commitWebSync(expected:["healthkit":expected],modes:["healthkit":["sessions":[["id":"phone-1"],["id":"web-2"]]]],sync:["endpoint":"https://example.test"])
check((try store.load(mode:"healthkit")?["sessions"] as? [[String:String]])?.count==2,"merge applies both records")
check(try store.load(mode:"web_sync")?["endpoint"] as? String=="https://example.test","sync receipt commits with data")
do {
  try store.commitWebSync(expected:["healthkit":expected],modes:["healthkit":["sessions":[]]],sync:[:])
  fatalError("stale local snapshot must fail")
}catch LocalStore.StoreError.invalidPayload {}
check((try store.load(mode:"healthkit")?["sessions"] as? [[String:String]])?.count==2,"stale snapshot cannot delete saved records")
print("PASS atomic phone sync and stale-snapshot protection")
