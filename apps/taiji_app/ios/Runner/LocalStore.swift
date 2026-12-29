import Foundation
import SQLite3

final class LocalStore {
  private var database: OpaquePointer?
  private let directory: URL
  enum StoreError: Error { case unavailable, invalidPayload }
  private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

  init(directoryURL: URL? = nil) throws {
    directory = try directoryURL ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("TaijiStore", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
    var excluded = directory
    var flags = URLResourceValues()
    flags.isExcludedFromBackup = true
    try excluded.setResourceValues(flags)
    let path = directory.appendingPathComponent("state.sqlite3").path
    guard sqlite3_open(path, &database) == SQLITE_OK else { throw StoreError.unavailable }
    try execute("PRAGMA journal_mode=DELETE")
    try execute("CREATE TABLE IF NOT EXISTS app_state (mode TEXT PRIMARY KEY NOT NULL, payload TEXT NOT NULL)")
    try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: path)
    try removeLegacyDemo()
  }
  deinit { sqlite3_close(database) }
  func load(mode: String) throws -> [String: Any]? {
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(database, "SELECT payload FROM app_state WHERE mode=?", -1, &statement, nil) == SQLITE_OK else { throw StoreError.unavailable }
    defer { sqlite3_finalize(statement) }
    sqlite3_bind_text(statement, 1, mode, -1, transient)
    let status = sqlite3_step(statement)
    if status == SQLITE_DONE { return nil }
    guard status == SQLITE_ROW, let bytes = sqlite3_column_text(statement, 0), let data = String(cString: bytes).data(using: .utf8), let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw StoreError.invalidPayload }
    return object
  }
  private func write(mode: String, payload: [String: Any]) throws {
    guard JSONSerialization.isValidJSONObject(payload) else { throw StoreError.invalidPayload }
    let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    guard let json = String(data: data, encoding: .utf8) else { throw StoreError.invalidPayload }
    var statement: OpaquePointer?
      guard sqlite3_prepare_v2(database, "INSERT INTO app_state(mode,payload) VALUES(?,?) ON CONFLICT(mode) DO UPDATE SET payload=excluded.payload", -1, &statement, nil) == SQLITE_OK else { throw StoreError.unavailable }
      defer { sqlite3_finalize(statement) }
      sqlite3_bind_text(statement, 1, mode, -1, transient)
      sqlite3_bind_text(statement, 2, json, -1, transient)
      guard sqlite3_step(statement) == SQLITE_DONE else { throw StoreError.unavailable }
  }
  func save(mode: String, payload: [String: Any]) throws {
    try execute("BEGIN IMMEDIATE TRANSACTION")
    do { try write(mode: mode, payload: payload); try execute("COMMIT") }
    catch { try? execute("ROLLBACK"); throw error }
  }
  func commitHealth(payload: [String: Any], sync: [String: Any]) throws {
    try execute("BEGIN IMMEDIATE TRANSACTION")
    do {
      try write(mode: "healthkit", payload: payload)
      try write(mode: "health_sync", payload: sync)
      try execute("COMMIT")
    } catch { try? execute("ROLLBACK"); throw error }
  }
  func prepareRecordImport() throws {
    try createImportBackup()
  }
  func commitWebSync(expected:[String:[String:Any]],modes:[String:[String:Any]],sync:[String:Any]) throws {
    guard modes.keys.allSatisfy({["settings","healthkit"].contains($0)}),
          expected.keys.allSatisfy({["settings","healthkit"].contains($0)}) else {throw StoreError.invalidPayload}
    try createImportBackup()
    try execute("BEGIN IMMEDIATE TRANSACTION")
    do {
      for (mode,original) in expected {
        guard NSDictionary(dictionary:try load(mode:mode) ?? [:]).isEqual(to:original) else {throw StoreError.invalidPayload}
      }
      for (mode,payload) in modes {try write(mode:mode,payload:payload)}
      try write(mode:"web_sync",payload:sync)
      try execute("COMMIT")
    }catch{try? execute("ROLLBACK");throw error}
  }
  private func createImportBackup() throws {
    let path=directory.appendingPathComponent("before-record-merge-\(UUID().uuidString).sqlite3")
    var copy:OpaquePointer?
    guard sqlite3_open(path.path,&copy) == SQLITE_OK, let destination=copy else {throw StoreError.unavailable}
    defer {sqlite3_close(destination)}
    guard let backup=sqlite3_backup_init(destination,"main",database,"main") else {throw StoreError.unavailable}
    let status=sqlite3_backup_step(backup,-1)
    let finished=sqlite3_backup_finish(backup)
    guard status == SQLITE_DONE, finished == SQLITE_OK else {throw StoreError.unavailable}
    var check:OpaquePointer?
    guard sqlite3_prepare_v2(destination,"PRAGMA integrity_check",-1,&check,nil) == SQLITE_OK else {throw StoreError.unavailable}
    defer {sqlite3_finalize(check)}
    guard sqlite3_step(check) == SQLITE_ROW, let value=sqlite3_column_text(check,0),String(cString:value) == "ok" else {throw StoreError.unavailable}
    for mode in ["healthkit","settings"] {
      var statement:OpaquePointer?
      guard sqlite3_prepare_v2(destination,"SELECT payload FROM app_state WHERE mode=?",-1,&statement,nil) == SQLITE_OK else {throw StoreError.unavailable}
      defer {sqlite3_finalize(statement)}
      sqlite3_bind_text(statement,1,mode,-1,transient)
      let step=sqlite3_step(statement)
      let original=try load(mode:mode)
      if step == SQLITE_DONE {guard original == nil else {throw StoreError.invalidPayload};continue}
      guard step == SQLITE_ROW, let raw=sqlite3_column_text(statement,0),
        let bytes=String(cString:raw).data(using:.utf8),
        let restored=try JSONSerialization.jsonObject(with:bytes) as? [String:Any],
        let original, NSDictionary(dictionary:restored).isEqual(to:original) else {throw StoreError.invalidPayload}
    }
    try FileManager.default.setAttributes([.protectionKey:FileProtectionType.complete],ofItemAtPath:path.path)
  }
  func writePersonalMemory(_ markdown:String) throws {
    let current=directory.appendingPathComponent("我的AI档案.md")
    let previous=directory.appendingPathComponent("我的AI档案.previous.md")
    let bytes=Data(markdown.utf8)
    if let existing=try? Data(contentsOf:current) {
      if existing == bytes {return}
      try existing.write(to:previous,options:[.atomic,.completeFileProtection])
    }
    try bytes.write(to:current,options:[.atomic,.completeFileProtection])
  }
  func clearAll() throws {
    try execute("BEGIN IMMEDIATE TRANSACTION")
    do { try execute("DELETE FROM app_state"); try execute("COMMIT") }
    catch { try? execute("ROLLBACK"); throw error }
    for file in try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)
      where file.lastPathComponent.hasPrefix("before-record-merge-") || ["我的AI档案.md","我的AI档案.previous.md"].contains(file.lastPathComponent) {
      try FileManager.default.removeItem(at:file)
    }
  }
  private func removeLegacyDemo() throws {
    var settings = try load(mode: "settings")
    let replaceSelection = settings?["mode"] as? String == "demo"
    if replaceSelection { settings?["mode"] = "healthkit" }
    try execute("BEGIN IMMEDIATE TRANSACTION")
    do {
      try execute("DELETE FROM app_state WHERE mode='demo'")
      if replaceSelection, let settings = settings { try write(mode: "settings", payload: settings) }
      try execute("COMMIT")
    } catch { try? execute("ROLLBACK"); throw error }
  }
  private func execute(_ sql: String) throws {
    guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw StoreError.unavailable }
  }
}
