import Foundation
import Security
import UIKit

final class JevConnection {
  static let shared = JevConnection()
  private let service = "com.taiji.jev"
  private let account = "typesafe-key-v1"
  private let consentPreference = "taiji.jev.health-consent-v1"
  private let coachConsentPreference = "taiji.jev.coach-consent-v1"
  private let client = JevHTTPClient()

  private var key: String? {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service, kSecAttrAccount as String: account,
      kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
    var value: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
          let data = value as? Data else { return nil }
    return String(data: data, encoding: .utf8)
  }
  var connected: Bool { key != nil }
  var consent: Bool { UserDefaults.standard.bool(forKey: consentPreference) }
  var coachConsent: Bool { UserDefaults.standard.bool(forKey: coachConsentPreference) }

  func configure(from root: UIViewController, completion: @escaping ([String: Any]) -> Void) {
    let alert = UIAlertController(title: "连接 Jev", message: "输入 TypeSafe 官方 Jev 密钥，仅保存在本机钥匙串。保存密钥不会发送健康数据。", preferredStyle: .alert)
    alert.addTextField { $0.isSecureTextEntry = true; $0.autocorrectionType = .no; $0.autocapitalizationType = .none }
    alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completion(reply("cancelled", "已取消")) })
    alert.addAction(UIAlertAction(title: "保存", style: .default) { _ in
      let value = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      guard !value.isEmpty else { completion(reply("error", "密钥不能为空")); return }
      let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: self.service, kSecAttrAccount as String: self.account]
      let attrs: [String: Any] = [kSecValueData as String: Data(value.utf8),
        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
      let updated = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
      let status = updated == errSecItemNotFound ? SecItemAdd(query.merging(attrs) { _, new in new } as CFDictionary, nil) : updated
      completion(reply(status == errSecSuccess ? "ok" : "error", status == errSecSuccess ? "密钥已保存，尚未验证连接。" : "保存失败，请解锁后重试。"))
    })
    root.present(alert, animated: true)
  }

  func authorize(from root: UIViewController, completion: @escaping ([String: Any]) -> Void) {
    let alert = UIAlertController(title: "启用 Jev 判断", message: "将睡眠时长和目标、近期运动均值和基线、睡眠中点偏差发送给 TypeSafe Jev（在美国处理），可能产生按量费用。不发送原始健康记录、聊天或相机画面。数据不足时不判断。", preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completion(reply("cancelled", "未启用 Jev")) })
    alert.addAction(UIAlertAction(title: "同意并启用", style: .default) { _ in
      UserDefaults.standard.set(true, forKey: self.consentPreference)
      completion(reply("ok", "已启用，可随时关闭。"))
    })
    root.present(alert, animated: true)
  }

  func authorizeCoach(from root: UIViewController, completion: @escaping ([String: Any]) -> Void) {
    let alert = UIAlertController(title: "启用 Jev 动作提醒", message: "练习时将动作部位匹配度、偏差持续时间及提醒间隔发送给 TypeSafe Jev（在美国处理），可能产生费用。不发送相机画面、视频、关节坐标或健康记录。", preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in completion(reply("cancelled", "未启用动作提醒")) })
    alert.addAction(UIAlertAction(title: "同意并启用", style: .default) { _ in
      UserDefaults.standard.set(true, forKey: self.coachConsentPreference)
      completion(reply("ok", "动作提醒已启用，可随时关闭。"))
    })
    root.present(alert, animated: true)
  }

  func disableCoach() { UserDefaults.standard.set(false, forKey: coachConsentPreference) }

  func evaluateCoach(_ payload: [String: Any], completion: @escaping ([String: Any]) -> Void) {
    guard coachConsent, let key else { completion(reply("unavailable", "请先设置密钥并启用动作提醒。")); return }
    let allowed = Set(["arms_score", "torso_score", "legs_score", "mismatch_seconds", "seconds_since_reminder"])
    guard Set(payload.keys) == Set(["model", "state", "questions"]),
          let state = payload["state"] as? [String: Any], Set(state.keys) == allowed,
          state.values.allSatisfy({ ($0 as? NSNumber)?.doubleValue.isFinite == true }),
          let questions = payload["questions"] as? [String: Any], Set(questions.keys) == Set(["reminder"]),
          payload["model"] as? String == "jev-latest" else { completion(reply("error", "动作摘要不完整，未发送。")); return }
    client.evaluate(payload: payload, key: key) { result in
      DispatchQueue.main.async {
        switch result {
        case .success(let body): completion(reply("ok", "", body))
        case .failure: completion(reply("unavailable", "Jev 动作提醒暂不可用。"))
        }
      }
    }
  }

  func disable() { UserDefaults.standard.set(false, forKey: consentPreference) }

  func evaluate(_ payload: [String: Any], completion: @escaping ([String: Any]) -> Void) {
    guard consent else { completion(reply("unavailable", "尚未启用 Jev 健康摘要处理。")); return }
    guard let key else { completion(reply("unavailable", "请先保存 Jev 密钥。")); return }
    let allowed = Set(["sleep_minutes", "sleep_goal_minutes", "recent_activity_minutes", "activity_baseline_minutes", "sleep_midpoint_deviation_minutes"])
    guard Set(payload.keys) == Set(["model", "state", "questions"]),
          let state = payload["state"] as? [String: Any], Set(state.keys) == allowed,
          state.values.allSatisfy({ ($0 as? NSNumber)?.doubleValue.isFinite == true }),
          let questions = payload["questions"] as? [String: Any], Set(questions.keys) == Set(["sleep", "activity", "regularity"]),
          payload["model"] as? String == "jev-latest" else {
      completion(reply("error", "今日摘要不完整，未发送。")); return
    }
    client.evaluate(payload: payload, key: key) { result in
      DispatchQueue.main.async {
        switch result {
        case .success(let body): completion(reply("ok", "Jev 已返回结果。", body))
        case .failure(let error):
          let message: String
          switch error {
          case .unauthorized: message = "Jev 密钥验证失败。"
          case .insufficientBalance: message = "Jev 账户余额不足。"
          case .rateLimited: message = "Jev 请求过于频繁，请稍后重试。"
          case .network: message = "Jev 暂时无法连接。"
          case .invalidResponse: message = "Jev 返回内容无法读取。"
          case .unavailable: message = "Jev 暂时不可用。"
          }
          completion(reply("unavailable", message))
        }
      }
    }
  }
}
