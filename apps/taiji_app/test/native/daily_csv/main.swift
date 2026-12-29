import Foundation
let data=try ExportFormatter.render(format:"daily_csv",payload:["state":["days":[["date":"2026-11-04","sleep_minutes":420,"exercise_minutes":0,"source":"=unsafe","zone":"UTC","data_mode":"healthkit"]],"chat":[["text":"must not appear"]]]])
let csv=String(data:data,encoding:.utf8)!
precondition(csv.contains("date,sleep_minutes,exercise_minutes"))
precondition(csv.contains("\"420\",\"0\""))
precondition(!csv.contains("must not appear"))
precondition(csv.contains("'=unsafe"))
print("PASS daily CSV rows, explicit zero, no chat, formula-safe cells")
