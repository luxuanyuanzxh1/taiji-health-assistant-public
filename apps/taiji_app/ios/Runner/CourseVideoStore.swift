import Foundation

struct CourseVideoStore {
  enum Role { case analysis, playback }
  let support: URL
  let analysisCatalog: URL
  let playbackCatalog: URL

  func directory(_ role: Role) throws -> URL {
    var url = support.appendingPathComponent(role == .analysis ? "LocalCourses" : "LocalCoursePlayback", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try url.setResourceValues(values)
    return url
  }

  func video(_ number: Int, role: Role) throws -> (url: URL, sha: String) {
    guard (1...97).contains(number),
          let row = try catalog(role).first(where: { $0["number"] as? Int == number }) else {
      throw issue("课程目录不可用。")
    }
    return try file(row, role: role)
  }

  func availablePlaybackIDs() throws -> [String] {
    try catalog(.playback).compactMap { row in
      (try? file(row, role: .playback))?.url.deletingPathExtension().lastPathComponent
    }
  }

  func trainingVideo(_ number: Int) throws -> (url: URL, sha: String) {
    try video(number, role: .playback)
  }

  private func catalog(_ role: Role) throws -> [[String: Any]] {
    let url = role == .analysis ? analysisCatalog : playbackCatalog
    guard let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]] else {
      throw issue("课程目录不可用。")
    }
    return rows
  }

  private func file(_ row: [String: Any], role: Role) throws -> (url: URL, sha: String) {
    guard let number = row["number"] as? Int, (1...97).contains(number),
          let bytes = row["bytes"] as? Int, bytes > 0,
          let sha = row["sha256"] as? String else { throw issue("课程目录不可用。") }
    let url = try directory(role).appendingPathComponent(String(format: "%03d.mp4", number))
    guard (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) == bytes else {
      throw issue(role == .playback ? "播放视频尚未导入或传输未完成。" : "原始分析视频尚未导入或传输未完成。")
    }
    return (url, sha)
  }

  private func issue(_ message: String) -> NSError {
    NSError(domain: "TaijiCourse", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
  }
}
