import Foundation
import CoreFoundation

enum DailyFeatureError: Error { case invalidArguments }

enum ReminderPolicy {
  static func isQuiet(minute: Int, enabled: Bool, start: Int, end: Int) -> Bool {
    guard enabled else { return false }
    return start < end ? minute >= start && minute < end : minute >= start || minute < end
  }
}

enum ExportFormatter {
  static func render(format: String, payload: [String: Any]) throws -> Data {
    guard JSONSerialization.isValidJSONObject(payload) else { throw DailyFeatureError.invalidArguments }
    if format == "json" { return try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) }
    if format == "daily_csv" {
      let days=(payload["state"] as? [String:Any])?["days"] as? [[String:Any]] ?? []
      let keys=["date","sleep_minutes","exercise_minutes","steps","workout_minutes","steps_source","workout_source","sleep_midpoint_minutes","nap_minutes","sleep_reason","source","zone","data_mode","computation_version","record_kind","revision_status","confirmed_at","source_description","export_rule_version"]
      var lines=[keys.joined(separator:",")]
      for day in days {
        let naps=day["naps"] as? [[String:Any]] ?? []
        var values=day;values["computation_version"]=day["computation_version"] ?? "legacy-unknown";values["revision_status"]=day["revision_status"] ?? "not_reconciled";values["export_rule_version"]=payload["rule_version"] ?? "legacy-unknown";values["nap_minutes"]=naps.isEmpty ? NSNull() : naps.reduce(0.0){$0+($1["minutes"] as? Double ?? 0)}
        lines.append(keys.map { key in
          var text=values[key].flatMap { $0 is NSNull ? nil : String(describing:$0) } ?? ""
          if let first=text.first,"=+-@\t\r\n".contains(first) {text="'"+text}
          return "\""+text.replacingOccurrences(of:"\"",with:"\"\"")+"\""
        }.joined(separator:","))
      }
      return Data((lines.joined(separator:"\r\n")+"\r\n").utf8)
    }
    guard format == "csv" else { throw DailyFeatureError.invalidArguments }
    var rows = ["path,type,value_json"]
    func visit(_ value: Any, _ path: String) throws {
      let type: String
      let encoded: Any
      if let map = value as? [String: Any] { type = "object"; encoded = [String: Any]()
        rows.append(try row(path, type, encoded))
        for key in map.keys.sorted() {
          try visit(map[key]!, path + "/" + key.replacingOccurrences(of:"~",with:"~0").replacingOccurrences(of:"/",with:"~1"))
        }
        return
      } else if let list = value as? [Any] { type = "array"; encoded = [Any]()
        rows.append(try row(path, type, encoded))
        for (index, item) in list.enumerated() { try visit(item, path + "/\(index)") }
        return
      } else if value is NSNull { type = "null"; encoded = value
      } else if value is String { type = "string"; encoded = value
      } else if let number = value as? NSNumber { type = CFGetTypeID(number) == CFBooleanGetTypeID() ? "boolean" : "number"; encoded = value
      } else { throw DailyFeatureError.invalidArguments }
      rows.append(try row(path, type, encoded))
    }
    try visit(payload, "")
    return Data((rows.joined(separator:"\r\n") + "\r\n").utf8)
  }
  private static func row(_ path: String, _ type: String, _ value: Any) throws -> String {
    let json = try JSONSerialization.data(withJSONObject:value, options:[.fragmentsAllowed,.sortedKeys])
    // JSON strings retain their leading quote; spreadsheet cells never start with user formula text.
    return [path, type, String(data:json, encoding:.utf8)!].map {
      "\"" + $0.replacingOccurrences(of:"\"",with:"\"\"") + "\""
    }.joined(separator:",")
  }
}

struct ReminderConfiguration {
  enum Failure: Error { case invalid, equalQuiet, insideQuiet }
  let enabled: Bool
  let data: [String: Any]
  init(_ args: [String: Any]) throws {
    func boolean(_ value: Any?) -> Bool? {
      guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
      return number.boolValue
    }
    func integer(_ value: Any?) -> Int? {
      guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
      return value as? Int
    }
    guard let enabled = boolean(args["enabled"]), let hour = integer(args["hour"]), (0...23).contains(hour),
          let minute = integer(args["minute"]), (0...59).contains(minute) else { throw Failure.invalid }
    let quiet: Bool, start: Int, end: Int
    if let raw = args["quiet_enabled"] { guard let value = boolean(raw) else { throw Failure.invalid }; quiet = value } else { quiet = true }
    if let raw = args["quiet_start"] { guard let value = integer(raw) else { throw Failure.invalid }; start = value } else { start = 1320 }
    if let raw = args["quiet_end"] { guard let value = integer(raw) else { throw Failure.invalid }; end = value } else { end = 480 }
    guard (0..<1440).contains(start), (0..<1440).contains(end) else { throw Failure.invalid }
    if enabled && quiet && start == end { throw Failure.equalQuiet }
    if enabled && ReminderPolicy.isQuiet(minute:hour*60+minute,enabled:quiet,start:start,end:end) { throw Failure.insideQuiet }
    self.enabled = enabled
    data = ["hour":hour,"minute":minute,"quiet_enabled":quiet,"quiet_start":start,"quiet_end":end]
  }
}

struct VoiceInputSignal {
  private var hasSignal = false
  mutating func observe(_ samples: UnsafeBufferPointer<Float>) -> Float {
    guard !samples.isEmpty else { return -120 }
    var sum: Float = 0
    for sample in samples {
      hasSignal = hasSignal || sample != 0
      sum += sample * sample
    }
    return 20 * log10(max(sqrt(sum / Float(samples.count)), 0.000001))
  }
  func isUnavailable(after seconds: TimeInterval) -> Bool {
    seconds >= 3 && !hasSignal
  }
}

struct VoiceRecordingFiles {
  let root: URL
  init(root: URL = FileManager.default.temporaryDirectory) { self.root = root }
  var directory: URL { root.appendingPathComponent("TaijiVoiceRecordings",isDirectory:true) }
  func cleanup() throws {
    let fm=FileManager.default
    if fm.fileExists(atPath:directory.path) {
      for file in try fm.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil) { try fm.removeItem(at:file) }
    }
    // Older builds stored only this app-owned prefix at the temp root.
    for file in try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil) where file.lastPathComponent.hasPrefix("taiji-voice-") && file.pathExtension=="wav" { try fm.removeItem(at:file) }
  }
  func create() throws -> URL {
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    let url=directory.appendingPathComponent(UUID().uuidString+".wav")
    try Data().write(to:url,options:[.atomic,.completeFileProtection])
    return url
  }
}

final class PairingIntent {
  enum Outcome { case saved, rejected, unconfigured, cancelled, saveFailed }
  private var generation=0
  func invalidate(){generation += 1}
  func connect(verify: (@escaping (Bool,Bool)->Void)->Void, save:@escaping ()->Bool, completion:@escaping (Outcome)->Void){
    generation += 1;let intent=generation
    verify { [weak self] verified,configured in
      guard let self,self.generation==intent else {completion(.cancelled);return}
      guard verified else {completion(.rejected);return}
      guard configured else {completion(.unconfigured);return}
      completion(save() ? .saved:.saveFailed)
    }
  }
}
