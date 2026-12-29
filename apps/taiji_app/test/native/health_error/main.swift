import Foundation
import HealthKit

let locked=healthReadFailure(NSError(domain:HKErrorDomain,code:HKError.Code.errorDatabaseInaccessible.rawValue,userInfo:[NSLocalizedDescriptionKey:"private-marker"]))
precondition(locked["status"] as? String == "locked")
precondition((locked["message"] as? String)?.contains("解锁") == true)
for error: Error? in [nil,NSError(domain:"other",code:HKError.Code.errorDatabaseInaccessible.rawValue),NSError(domain:HKErrorDomain,code:-123)] {
  let result=healthReadFailure(error)
  precondition(result["status"] as? String == "error")
  precondition((result["message"] as? String)?.contains("private-marker") == false)
}
print("Health read failure boundary: 4 cases passed")
