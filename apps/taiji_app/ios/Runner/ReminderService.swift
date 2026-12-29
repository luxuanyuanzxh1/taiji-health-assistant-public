import Foundation
import UserNotifications

final class ReminderService {
  private let center = UNUserNotificationCenter.current()
  private let identifier = "app.taiji.daily.v1"
  private let settingsKey = "taiji.daily.reminder.configuration"
  private var generation = 0
  private var config: [String: Any] {
    UserDefaults.standard.dictionary(forKey:settingsKey) ?? ["hour":9,"minute":0,"quiet_enabled":true,"quiet_start":1320,"quiet_end":480]
  }
  func status(_ completion: @escaping ([String: Any]) -> Void) {
    center.getNotificationSettings { settings in
      self.center.getPendingNotificationRequests { requests in
        let request = requests.first { $0.identifier == self.identifier }
        let authorization: String
        switch settings.authorizationStatus {
        case .authorized: authorization = "authorized"
        case .provisional, .ephemeral: authorization = "provisional"
        case .denied: authorization = "denied"
        default: authorization = "not_determined"
        }
        var data = request?.content.userInfo as? [String: Any] ?? self.config
        let allowed = authorization == "authorized" || authorization == "provisional"
        data["enabled"] = request != nil && allowed
        data["authorization"] = authorization
        data["next_fire"] = (request?.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate().map { ISO8601DateFormatter().string(from:$0) } as Any? ?? NSNull()
        DispatchQueue.main.async { completion(reply("ok", "已查询系统提醒状态", data)) }
      }
    }
  }
  func set(_ args: [String: Any], completion: @escaping ([String: Any]) -> Void) {
    let configuration: ReminderConfiguration
    do { configuration = try ReminderConfiguration(args) }
    catch ReminderConfiguration.Failure.equalQuiet { completion(reply("error","勿扰起止不能相同；不需要勿扰时请关闭")); return }
    catch ReminderConfiguration.Failure.insideQuiet { completion(reply("error","提醒时间位于勿扰时段，请调整；原提醒保持不变")); return }
    catch { completion(reply("error","提醒参数无效")); return }
    generation += 1
    let token = generation, enabled = configuration.enabled, next = configuration.data
    if !enabled {
      center.removePendingNotificationRequests(withIdentifiers:[identifier])
      center.removeDeliveredNotifications(withIdentifiers:[identifier])
      UserDefaults.standard.set(next, forKey:settingsKey)
      status { completion(reply("ok","本 App 每日提醒已关闭",$0["data"] as? [String: Any] ?? [:])) }
      return
    }
    center.getNotificationSettings { settings in
      if settings.authorizationStatus == .notDetermined {
        self.center.requestAuthorization(options:[.alert,.sound]) { allowed, error in
          DispatchQueue.main.async {
            guard token == self.generation else { completion(reply("cancelled","设置已取消")); return }
            if error != nil { completion(reply("error","系统通知授权失败")); return }
            guard allowed else { self.denied(completion); return }
            self.schedule(next, token:token, completion:completion)
          }
        }
      } else {
        DispatchQueue.main.async {
          guard token == self.generation else { completion(reply("cancelled","设置已取消")); return }
          guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional || settings.authorizationStatus == .ephemeral else { self.denied(completion); return }
          self.schedule(next, token:token, completion:completion)
        }
      }
    }
  }
  private func denied(_ completion: @escaping ([String: Any]) -> Void) {
    status { completion(reply("denied","系统通知未允许，请在 iPhone 设置中开启通知",$0["data"] as? [String: Any] ?? [:])) }
  }
  private func schedule(_ config: [String: Any], token: Int, completion: @escaping ([String: Any]) -> Void) {
    let content = UNMutableNotificationContent()
    content.title = "留一点时间给自己"
    content.body = "打开太极伙伴，选择今天的安排。"
    content.sound = .default
    content.userInfo = config
    var date = DateComponents()
    date.hour = config["hour"] as? Int; date.minute = config["minute"] as? Int
    // No fixed timeZone: daily matching follows the device's local wall clock.
    let trigger = UNCalendarNotificationTrigger(dateMatching:date, repeats:true)
    let request = UNNotificationRequest(identifier:identifier, content:content, trigger:trigger)
    center.add(request) { error in
      DispatchQueue.main.async {
        guard token == self.generation else {
          self.center.removePendingNotificationRequests(withIdentifiers:[self.identifier])
          completion(reply("cancelled","设置已取消")); return
        }
        guard error == nil else { completion(reply("error","系统未能保存提醒，未宣称设置成功")); return }
        UserDefaults.standard.set(config, forKey:self.settingsKey)
        self.status { response in
          let data = response["data"] as? [String: Any] ?? [:]
          completion(reply(data["enabled"] as? Bool == true ? "ok" : "error", data["enabled"] as? Bool == true ? "每日提醒已由系统确认" : "系统未确认有效提醒", data))
        }
      }
    }
  }
  func clear() {
    generation += 1
    center.removePendingNotificationRequests(withIdentifiers:[identifier])
    center.removeDeliveredNotifications(withIdentifiers:[identifier])
    UserDefaults.standard.removeObject(forKey:settingsKey)
  }
}
