from pathlib import Path
import subprocess
root = Path(__file__).resolve().parents[1] / "EngineLab"
source = (root / "LabReminders.swift").read_text(encoding="utf-8")
code = (root / "LabReceiptTable.swift").read_text(encoding="utf-8").split("#if canImport(SwiftUI)")[0]
code += "enum Clock {\n" + source[source.index("    static func nextTime"):source.index("    static func remove")] + "}\n"
code += """
let table = LabReceiptTable(#"[{"pris":"–"},{"pris":null},{"pris":" "},{"pris":"12,75"}]"#)!
precondition((0..<4).map { table.spokenValue($0,0) } == ["–","Ingen værdi","Ingen værdi","12,75"])
let iso = ISO8601DateFormatter()
func check(_ zone:String, _ now:String, _ expected:String?) {
    var cal = Calendar(identifier:.gregorian)
    cal.timeZone = TimeZone(identifier:zone)!
    let result = Clock.nextTime("02:30",now:iso.date(from:now)!,calendar:cal)
    precondition(result.map {iso.string(from:$0)} == expected, String(describing: result))
}
check("Europe/Copenhagen","2026-03-28T20:00:00Z",nil)
check("Europe/Copenhagen","2026-10-24T20:00:00Z","2026-10-25T00:30:00Z")
check("Pacific/Kiritimati","2026-10-24T20:00:00Z","2026-10-25T12:30:00Z")
print("PASS receipt values and DST/time zone cases")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
