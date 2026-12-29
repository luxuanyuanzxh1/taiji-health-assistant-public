import Foundation
import HealthKit

func healthReadFailure(_ error: Error?) -> [String: Any] {
  let value = error as NSError?
  let locked = value?.domain == HKErrorDomain && value?.code == HKError.Code.errorDatabaseInaccessible.rawValue
  return ["status": locked ? "locked" : "error",
          "message": locked ? "健康数据受锁屏保护，请解锁手机后重试；原有记录与同步游标保留。" : "健康读取失败，原有记录与同步游标保留。",
          "data": [:]]
}
