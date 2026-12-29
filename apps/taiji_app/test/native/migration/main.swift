import Foundation

let root = URL(fileURLWithPath: CommandLine.arguments[1])
for name in ["legacy", "real"] {
  let folder = root.appendingPathComponent(name)
  let store = try LocalStore(directoryURL: folder)
  let demo = try store.load(mode: "demo")
  precondition(demo == nil)
  let health = try store.load(mode: "healthkit")!
  precondition(NSDictionary(dictionary: health) == NSDictionary(dictionary: ["goal": 450, "chat": [["text": "synthetic retained record"]], "days": []] as [String: Any]))
  let anchors = try store.load(mode: "health_sync")!
  precondition(NSDictionary(dictionary: anchors) == NSDictionary(dictionary: ["anchors": ["sleep": "synthetic-anchor"]]))
  let settings = try store.load(mode: "settings")!
  precondition(NSDictionary(dictionary: settings) == NSDictionary(dictionary: ["mode": "healthkit", "firstRun": false, "volume": 0.4, "reducedMotion": true]))
  let reload = try LocalStore(directoryURL: folder)
  let reloadedDemo = try reload.load(mode: "demo")
  precondition(reloadedDemo == nil)
}
var refused = false
do { _ = try LocalStore(directoryURL: root.appendingPathComponent("corrupt")) }
catch { refused = true }
precondition(refused)
print("Native migration: legacy/real selection preserve all real records and anchors; corrupt settings refused.")
