import Foundation

func check(_ condition: @autoclosure () -> Bool, _ name: String) {
  if !condition() { fatalError("FAIL: \(name)") }
}
let payload: [String: Any] = ["schema_version":1,"data_mode":"demo","rule_version":"test", "source":"synthetic", "zone":NSNull(), "state":["chat":[["text":"=1+1,\n\"茶\"", "role":"user"]],"days":[],"goal":NSNull(),"precision":1.23456789012345,"sessions":[["score":NSNull(),"recognition":"none"]],"snapshots":[["state":NSNull()]],"goalVersions":[["minutes":480]],"~key/with/slash":["+SUM(A1)","-1+2","@SUM(A1)","\t=1+1","你好"]]]
let json = try ExportFormatter.render(format: "json", payload: payload)
let decoded = try JSONSerialization.jsonObject(with: json) as! NSDictionary
check(decoded == payload as NSDictionary, "JSON complete roundtrip")
var realPayload = payload; realPayload["data_mode"] = "healthkit"
let realData = try ExportFormatter.render(format:"json",payload:realPayload)
let realDecoded = try JSONSerialization.jsonObject(with:realData) as! [String:Any]
check(realDecoded["data_mode"] as? String == "healthkit", "real export mode preserved")
check(decoded["data_mode"] as? String == "demo", "demo export remains separate")
let csv = String(data: try ExportFormatter.render(format: "csv", payload: payload), encoding:.utf8)!
check(csv.contains("path,type,value_json"), "tabular header")
do { _ = try ExportFormatter.render(format:"json",payload:["bad":Double.nan]); fatalError("NaN accepted") } catch {}
check(csv.contains("1.23456789012345"), "precision")
check(csv.contains("null"), "null preserved")
check(csv.contains("=1+1"), "formula remains encoded in JSON string")
try json.write(to: URL(fileURLWithPath: CommandLine.arguments[1] + "/fixture.json"))
try csv.write(toFile: CommandLine.arguments[1] + "/fixture.csv", atomically:true, encoding:.utf8)
do { _ = try ExportFormatter.render(format: "xml", payload:payload); fatalError("invalid format accepted") } catch {}
check(ReminderPolicy.isQuiet(minute:23*60, enabled:true, start:1320, end:480), "cross midnight late")
check(ReminderPolicy.isQuiet(minute:7*60, enabled:true, start:1320, end:480), "cross midnight early")
check(!ReminderPolicy.isQuiet(minute:480, enabled:true, start:1320, end:480), "end exclusive")
check(!ReminderPolicy.isQuiet(minute:9*60, enabled:true, start:1320, end:480), "day allowed")
check(!ReminderPolicy.isQuiet(minute:100, enabled:false, start:1320, end:480), "disabled")
let valid: [String: Any] = ["enabled":true,"hour":9,"minute":0]
let defaults = try ReminderConfiguration(valid)
check(defaults.data["quiet_start"] as? Int == 1320, "defaults")
for invalid: [String: Any] in [
  ["enabled":true,"hour":24,"minute":0], ["enabled":true,"hour":9,"minute":60],
  ["enabled":true,"hour":9,"minute":0,"quiet_start":480,"quiet_end":480],
  ["enabled":true,"hour":23,"minute":0], ["enabled":true,"hour":true,"minute":0],
  ["enabled":true,"hour":9,"minute":0,"quiet_enabled":"yes"]
] {
  do { _ = try ReminderConfiguration(invalid); fatalError("invalid reminder accepted") } catch {}
}
let disabled = try ReminderConfiguration(["enabled":false,"hour":23,"minute":0])
check(disabled.enabled == false, "disable unaffected by quiet hours")
print("PASS native formatter and reminder policy")
