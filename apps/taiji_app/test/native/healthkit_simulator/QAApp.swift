import UIKit
import HealthKit

@main
final class QAApp: UIResponder, UIApplicationDelegate {
  var window: UIWindow?
  private let label = UILabel()
  private let writer = HKHealthStore()
  private let service = HealthKitService()
  private var checks: [String] = []
  private var ownedSamples: [HKSample] = []
  private let startedAt = Date().timeIntervalSince1970
  func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool { true }
  func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
    let config = UISceneConfiguration(name:"QA", sessionRole:session.role); config.delegateClass = QAScene.self; return config
  }
  func start(scene: UIWindowScene) {
    let controller = UIViewController()
    controller.view.backgroundColor = .systemBackground
    label.numberOfLines = 0; label.textAlignment = .center
    label.text = "太极健康独立合成验收\n仅本模拟器，不连接真实手机\n等待系统健康授权"
    label.frame = CGRect(x: 20, y: 100, width: 350, height: 600)
    controller.view.addSubview(label)
    window = UIWindow(windowScene: scene); window?.rootViewController = controller; window?.makeKeyAndVisible()
    Task { @MainActor in await run() }
  }
  private func require(_ condition: @autoclosure () -> Bool, _ name: String) throws {
    guard condition() else { throw NSError(domain: "TaijiQA", code: 1, userInfo: [NSLocalizedDescriptionKey: name]) }
    checks.append(name)
  }
  private func authorization() async throws {
    let steps = HKQuantityType.quantityType(forIdentifier: .stepCount)!
    let reads: Set<HKObjectType> = [steps, HKQuantityType.quantityType(forIdentifier: .appleExerciseTime)!, HKCategoryType.categoryType(forIdentifier: .sleepAnalysis)!, HKObjectType.workoutType()]
    try await writer.requestAuthorization(toShare: [steps], read: reads)
    let status = await withCheckedContinuation { continuation in service.request { continuation.resume(returning: $0) } }
    try require(status["status"] as? String == "ok", "authorization_completed")
  }
  private func sync(_ store: LocalStore) async -> [String: Any] {
    await withCheckedContinuation { continuation in service.prepare(store: store) { continuation.resume(returning: $0) } }
  }
  private func data(_ reply: [String:Any]) throws -> [String:Any] {
    try require(reply["status"] as? String == "ok", "native_read_ok")
    return reply["data"] as! [String:Any]
  }
  private func commit(_ reply: [String:Any], _ store: LocalStore) throws {
    let state = try data(reply)
    let result = service.commit(batchID: state["batch_id"] as! String, payload: ["qa":true], store: store)
    try require(result["status"] as? String == "ok", "native_atomic_commit_ok")
  }
  private func records(_ reply: [String:Any]) -> [[String:Any]] { (reply["data"] as? [String:Any])?["records"] as? [[String:Any]] ?? [] }
  private func syntheticSample() -> HKQuantitySample {
    let end = Date().addingTimeInterval(-60)
    return HKQuantitySample(type: HKQuantityType.quantityType(forIdentifier: .stepCount)!, quantity: HKQuantity(unit: .count(), doubleValue: 17), start: end.addingTimeInterval(-60), end: end, metadata: [HKMetadataKeyWasUserEntered:true])
  }
  private func run() async {
    do {
      try await authorization()
      let store = try LocalStore(directoryURL: FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("HealthQA-"+UUID().uuidString))
      let baseline = await sync(store); try commit(baseline, store)
      let sample = syntheticSample(); ownedSamples.append(sample); try await writer.save(sample)
      let added = await sync(store)
      try require(records(added).contains { $0["id"] as? String == sample.uuid.uuidString && $0["value"] as? Double == 17 }, "real_healthkit_insert_seen")
      try commit(added, store)
      let repeated = await sync(store)
      try require(records(repeated).filter { $0["id"] as? String == sample.uuid.uuidString }.count == 1, "incremental_reread_no_duplicate")
      try commit(repeated, store)
      try await writer.delete(sample)
      let deleted = await sync(store)
      try require(!records(deleted).contains { $0["id"] as? String == sample.uuid.uuidString }, "real_healthkit_delete_removed")
      try require(((deleted["data"] as? [String:Any])?["returned_deletions"] as? Int ?? 0) > 0, "anchored_deletion_received")
      try commit(deleted, store)
      let second = syntheticSample(); ownedSamples.append(second); try await writer.save(second)
      let before = try JSONSerialization.data(withJSONObject: store.load(mode:"health_sync")!, options:.sortedKeys)
      let staged = await sync(store); let stagedData = try data(staged)
      service.cancel()
      let stale = service.commit(batchID: stagedData["batch_id"] as! String, payload:["qa":true], store:store)
      try require(stale["status"] as? String == "cancelled", "cancel_rejects_stale_commit")
      let after = try JSONSerialization.data(withJSONObject: store.load(mode:"health_sync")!, options:.sortedKeys)
      try require(before == after, "cancel_keeps_persisted_rows_and_anchors")
      let permission = await withCheckedContinuation { continuation in service.request { continuation.resume(returning:$0) } }
      try require(permission["status"] as? String == "ok", "retry_authorization_completed")
      let retried = await sync(store)
      try require(records(retried).contains { $0["id"] as? String == second.uuid.uuidString }, "cancelled_sample_reappears_on_retry")
      try commit(retried, store)
      // Only synthetic objects created in this run are removed; no broad deletion API is used.
      try await writer.delete(second)
      let cleaned = await sync(store); try commit(cleaned, store)
      try require(!records(cleaned).contains { $0["id"] as? String == second.uuid.uuidString }, "owned_fixture_cleanup_seen")
      let bulk = (0..<501).map { _ in syntheticSample() }
      ownedSamples.append(contentsOf:bulk)
      let bulkIDs = Set(bulk.map { $0.uuid.uuidString })
      try await writer.save(bulk)
      let paged = await sync(store)
      try require(records(paged).filter { bulkIDs.contains($0["id"] as? String ?? "") }.count == 501, "native_501_samples_pagination_complete")
      try require(((paged["data"] as? [String:Any])?["returned_samples"] as? Int ?? 0) >= 501, "native_501_samples_returned")
      try commit(paged, store)
      let stable = await sync(store)
      try require(records(stable).filter { bulkIDs.contains($0["id"] as? String ?? "") }.count == 501, "native_paginated_reread_no_duplicate")
      try commit(stable, store)
      try await writer.delete(bulk)
      let bulkDeleted = await sync(store)
      try require(!records(bulkDeleted).contains { bulkIDs.contains($0["id"] as? String ?? "") }, "native_501_deleted_samples_removed")
      try require(((bulkDeleted["data"] as? [String:Any])?["returned_deletions"] as? Int ?? 0) >= 501, "native_501_deletions_pagination_complete")
      try commit(bulkDeleted, store)
      let unchanged = try JSONSerialization.data(withJSONObject: store.load(mode:"health_sync")!, options:.sortedKeys)
      let interrupted = await withCheckedContinuation { continuation in
        service.prepare(store:store) { continuation.resume(returning:$0) }
        service.cancel()
      }
      try require(interrupted["status"] as? String == "cancelled", "inflight_query_cancelled")
      let afterInterrupt = try JSONSerialization.data(withJSONObject: store.load(mode:"health_sync")!, options:.sortedKeys)
      try require(unchanged == afterInterrupt, "inflight_cancel_keeps_anchors")
      finish(success:true, error:nil)
    } catch { finish(success:false, error:String(describing:error)) }
  }
  private func finish(success: Bool, error: String?) {
    let report: [String:Any] = ["started_at":startedAt,"passed":success,"checks":checks,"error":error as Any? ?? NSNull(),"environment":"isolated iOS simulator; synthetic step records only","production_sources":["HealthKitService.swift","HealthReadFailure.swift","LocalStore.swift"]]
    let bytes = try! JSONSerialization.data(withJSONObject:report, options:[.prettyPrinted,.sortedKeys])
    try! bytes.write(to:FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("result.json"))
    label.text = success ? "合成健康原生验收通过\n新增、增量、删除、取消、重试\n全部通过\n未连接真实手机" : "验收失败\n"+(error ?? "未知错误")
    print("TAIJI_HEALTH_QA_"+(success ? "PASS" : "FAIL"))
  }
}

final class QAScene: UIResponder, UIWindowSceneDelegate {
  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
    (UIApplication.shared.delegate as! QAApp).start(scene:scene as! UIWindowScene)
  }
}
