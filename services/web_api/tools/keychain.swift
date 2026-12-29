import Foundation
import Security

let args=CommandLine.arguments
guard args.count==3, ["minimax","jev"].contains(args[2]) else {exit(2)}
let query:[String:Any]=[kSecClass as String:kSecClassGenericPassword,
  kSecAttrService as String:"com.taiji.web-api",kSecAttrAccount as String:args[2]]
switch args[1] {
case "set":
  let data=FileHandle.standardInput.readDataToEndOfFile()
  guard let text=String(data:data,encoding:.utf8),!text.isEmpty,text.count<=4096 else {exit(2)}
  let attributes:[String:Any]=[kSecValueData as String:data,kSecAttrAccessible as String:kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
  let updated=SecItemUpdate(query as CFDictionary,attributes as CFDictionary)
  let status=updated==errSecItemNotFound ? SecItemAdd(query.merging(attributes){_,new in new} as CFDictionary,nil):updated
  exit(status==errSecSuccess ? 0:1)
case "get":
  var item:CFTypeRef?
  let status=SecItemCopyMatching(query.merging([kSecReturnData as String:true]){_,new in new} as CFDictionary,&item)
  guard status==errSecSuccess,let data=item as? Data else {exit(1)}
  FileHandle.standardOutput.write(data)
case "has":
  var item:CFTypeRef?
  let status=SecItemCopyMatching(query.merging([kSecReturnAttributes as String:true]){_,new in new} as CFDictionary,&item)
  exit(status==errSecSuccess ? 0:1)
case "remove":
  let status=SecItemDelete(query as CFDictionary)
  exit(status==errSecSuccess || status==errSecItemNotFound ? 0:1)
default:exit(2)
}
