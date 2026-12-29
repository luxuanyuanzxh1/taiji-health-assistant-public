import Foundation
import HealthKit

// All mutable state is owned by the main queue. Query callbacks re-enter it.
final class HealthKitService {
  typealias Reply = ([String: Any]) -> Void
  private let health = HKHealthStore()
  private var generation = 0
  private var query: HKQuery?
  private var completion: Reply?
  private var returnedSamples = 0, returnedDeletions = 0
  private var consentRequested = false
  private var staged: [String: Any]?
  private var stagedID: String?
  private let iso: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
  }()
  private var types: [(String, HKSampleType)] {
    [("sleep", HKObjectType.categoryType(forIdentifier: .sleepAnalysis)!),
     ("exercise", HKObjectType.quantityType(forIdentifier: .appleExerciseTime)!),
     ("steps", HKObjectType.quantityType(forIdentifier: .stepCount)!),
     ("workout", HKObjectType.workoutType())]
  }
  private func reply(_ status: String, _ message: String, _ data: [String: Any] = [:]) -> [String: Any] {
    ["status": status, "message": message, "data": data]
  }
  func request(_ result: @escaping Reply) {
    guard HKHealthStore.isHealthDataAvailable() else { result(reply("unavailable", "这台设备不支持 Apple 健康读取。")); return }
    let token = generation
    health.requestAuthorization(toShare: [], read: Set(types.map { $0.1 })) { [weak self] completed, _ in
      DispatchQueue.main.async {
        guard let self, token == self.generation else { result(["status":"cancelled","message":"权限流程已停止","data":[:]]); return }
        self.consentRequested = completed
        result(self.reply(completed ? "ok" : "error", completed ? "权限流程已完成；实际可读情况由同步结果体现，空结果不能说明拒绝。" : "健康权限流程未完成，请稍后重试。", ["request_completed": completed]))
      }
    }
  }
  func cancel() {
    generation += 1
    consentRequested = false
    if let query { health.stop(query) }
    query = nil; staged = nil; stagedID = nil
    let done = completion; completion = nil
    done?(reply("cancelled", "同步已停止，未提交的读取不保存。"))
  }
  func prepare(store: LocalStore, result: @escaping Reply) {
    guard HKHealthStore.isHealthDataAvailable() else { result(reply("unavailable", "这台设备不支持 Apple 健康读取。")); return }
    guard consentRequested else { result(reply("error", "请先阅读用途并请求健康读取，再主动同步。")); return }
    guard completion == nil, staged == nil else { result(reply("error", "已有同步处理中，请先停止或完成。")); return }
    do {
      let old = try store.load(mode: "health_sync") ?? [:]
      var calendar = Calendar(identifier: .gregorian); calendar.timeZone = .current
      let now = Date(), from = calendar.date(byAdding: .day, value: -45, to: now)!
      let predicateStart = (old["predicate_start"] as? String).flatMap { iso.date(from: $0) } ?? from
      let saved = old["records"] as? [[String: Any]] ?? []
      let records = Dictionary(uniqueKeysWithValues: saved.compactMap { row -> (String,[String:Any])? in guard let id = row["id"] as? String else { return nil }; return (id,row) })
      completion = result
      returnedSamples = 0; returnedDeletions = 0
      let token = generation
      readType(index: 0, token: token, predicateStart: predicateStart, from: from, now: now, records: records, anchors: old["anchors"] as? [String: String] ?? [:])
    } catch { result(reply("error", "同步游标读取失败，原有记录保留。")) }
  }
  private func fail(_ token: Int, error: Error? = nil) {
    guard token == generation else { return }
    query = nil; staged = nil; stagedID = nil
    let done = completion; completion = nil
    done?(healthReadFailure(error))
  }
  private func readType(index: Int, token: Int, predicateStart: Date, from: Date, now: Date, records: [String:[String:Any]], anchors: [String:String]) {
    guard token == generation else { return }
    if index == types.count {
      let rows = records.values.filter { ($0["end"] as? String).flatMap { iso.date(from: $0) }.map { $0 > from } ?? false }
      let id = UUID().uuidString
      let committedRows = rows.map { original -> [String:Any] in
        var row = original
        if row["batch_id"] == nil { row["batch_id"] = id }
        row["data_mode"] = "healthkit"
        return row
      }
      let state: [String:Any] = ["records": committedRows, "zone":TimeZone.current.identifier, "anchors":anchors,"predicate_start":iso.string(from:predicateStart),"last_read":iso.string(from:now),"batch_id":id]
      staged = state; stagedID = id; query = nil
      let done = completion; completion = nil
      done?(reply("ok", "读取已暂存，计算与保存完成后才更新本地记录。", ["batch_id":id,"records":committedRows,"last_read":iso.string(from:now),"zone":TimeZone.current.identifier,"windows":windows(now:now),"returned_samples":returnedSamples,"returned_deletions":returnedDeletions]))
      return
    }
    let (name, type) = types[index]
    let anchor: HKQueryAnchor?
    do {
      if let encoded = anchors[name] {
        guard let bytes = Data(base64Encoded: encoded) else { fail(token); return }
        anchor = try NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: bytes)
        guard anchor != nil else { fail(token); return }
      } else { anchor = nil }
    } catch { fail(token); return }
    // Keep the predicate identical for a saved anchor; a rolling cutoff is applied only to staged raw rows.
    let predicate = HKQuery.predicateForSamples(withStart: predicateStart, end: nil, options: [])
    let q = HKAnchoredObjectQuery(type:type, predicate:predicate, anchor:anchor, limit:500) { [weak self] _, samples, deleted, newAnchor, error in
      DispatchQueue.main.async {
        guard let self, token == self.generation else { return }
        guard error == nil, let newAnchor else { self.fail(token, error: error); return }
        self.returnedSamples += samples?.count ?? 0; self.returnedDeletions += deleted?.count ?? 0
        var nextRecords = records, nextAnchors = anchors
        for deletion in deleted ?? [] { nextRecords.removeValue(forKey: deletion.uuid.uuidString) }
        for sample in samples ?? [] { nextRecords[sample.uuid.uuidString] = self.record(sample, type:name) }
        do {
          nextAnchors[name] = try NSKeyedArchiver.archivedData(withRootObject:newAnchor, requiringSecureCoding:true).base64EncodedString()
        } catch { self.fail(token); return }
        let more = (samples?.count ?? 0) + (deleted?.count ?? 0) >= 500
        self.readType(index:more ? index : index+1, token:token, predicateStart:predicateStart, from:from, now:now, records:nextRecords, anchors:nextAnchors)
      }
    }
    query = q; health.execute(q)
  }
  private func record(_ sample: HKSample, type: String) -> [String:Any] {
    let revision = sample.sourceRevision
    var row: [String:Any] = [
      "id": sample.uuid.uuidString, "type": type,
      "start": iso.string(from:sample.startDate), "end": iso.string(from:sample.endDate),
      "source_id": revision.source.bundleIdentifier + "|" + (revision.productType ?? "unknown") + "|" + (sample.device?.localIdentifier ?? "unknown"),
      "source_bundle": revision.source.bundleIdentifier, "source_name": revision.source.name,
      "source_version": revision.version.map { $0 as Any } ?? NSNull(),
      "product_type": revision.productType.map { $0 as Any } ?? NSNull(),
      "os_version": [revision.operatingSystemVersion.majorVersion,revision.operatingSystemVersion.minorVersion,revision.operatingSystemVersion.patchVersion],
      "zone": (sample.metadata?[HKMetadataKeyTimeZone] as? String).map { $0 as Any } ?? NSNull(),
      "is_watch": revision.productType?.hasPrefix("Watch") == true
    ]
    if let device = sample.device {
      row["device"] = [
        "name": device.name.map { $0 as Any } ?? NSNull(),
        "manufacturer": device.manufacturer.map { $0 as Any } ?? NSNull(),
        "model": device.model.map { $0 as Any } ?? NSNull(),
        "hardware_version": device.hardwareVersion.map { $0 as Any } ?? NSNull(),
        "software_version": device.softwareVersion.map { $0 as Any } ?? NSNull(),
        "local_identifier": device.localIdentifier.map { $0 as Any } ?? NSNull()
      ]
    }
    if let sleep = sample as? HKCategorySample { row["value"] = sleep.value; row["unit"] = "category" }
    if let quantity = sample as? HKQuantitySample {
      let unit = type == "steps" ? HKUnit.count() : HKUnit.minute()
      row["value"] = quantity.quantity.doubleValue(for:unit); row["unit"] = type == "steps" ? "count" : "min"
    }
    if let workout = sample as? HKWorkout { row["value"] = workout.duration/60; row["unit"] = "min"; row["activity_type"] = workout.workoutActivityType.rawValue }
    return row
  }
  private func windows(now: Date) -> [[String:Any]] {
    var cal = Calendar(identifier:.gregorian); cal.timeZone = .current
    let today = cal.startOfDay(for:now)
    return (0..<45).reversed().map { offset in
      let day = cal.date(byAdding:.day,value:-offset,to:today)!
      let prior = cal.date(byAdding:.day,value:-1,to:day)!
      let components = cal.dateComponents([.year,.month,.day],from:day)
      return ["date":String(format:"%04d-%02d-%02d",components.year!,components.month!,components.day!),"day_start":iso.string(from:day),"day_end":iso.string(from:cal.date(byAdding:.day,value:1,to:day)!),"sleep_start":iso.string(from:cal.date(bySettingHour:12,minute:0,second:0,of:prior)!),"sleep_end":iso.string(from:cal.date(bySettingHour:12,minute:0,second:0,of:day)!)]
    }
  }
  func clock(batchID: String, instants: [String]) -> [String:Any] {
    guard batchID == stagedID else { return reply("cancelled", "读取批次已失效。") }
    var cal = Calendar(identifier:.gregorian); cal.timeZone = TimeZone(identifier: staged?["zone"] as? String ?? "") ?? .current
    var minutes: [Double] = []
    for instant in instants {
      guard let date = iso.date(from:instant) else { return reply("error", "无效时间。") }
      let c = cal.dateComponents([.hour,.minute,.second],from:date)
      minutes.append(Double(c.hour! * 60 + c.minute!) + Double(c.second!)/60)
    }
    return reply("ok", "", ["minutes":minutes])
  }
  func commit(batchID: String, payload: [String:Any], store: LocalStore) -> [String:Any] {
    guard batchID == stagedID, let staged else { return reply("cancelled", "读取批次已失效，未保存。") }
    do {
      try store.commitHealth(payload:payload, sync:staged)
      self.staged = nil; stagedID = nil
      #if DEBUG
      let records = staged["records"] as? [[String:Any]] ?? []
      if records.isEmpty { print("TAIJI_HEALTH_SYNC_EMPTY") }
      else if records.contains(where: { $0["is_watch"] as? Bool == true }) { print("TAIJI_HEALTH_SYNC_OK_WATCH") }
      else { print("TAIJI_HEALTH_SYNC_OK") }
      #endif
      return reply("ok", "健康记录已保存。")
    } catch { self.staged = nil; stagedID = nil; return reply("error", "同步保存失败，原有记录与游标保留。") }
  }
}
