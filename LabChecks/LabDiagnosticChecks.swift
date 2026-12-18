import Foundation

@main struct LabDiagnosticChecks {
    @MainActor static func main() throws {
        let sampler = LabMetrics(read:{ .init(footprint:128,available:4_321) })
        var test = LabTestProgress()
        let id = test.begin()!
        test.record(id,.tools,.passed,0.3)
        test.record(id,.model,.failed,12.25)
        sampler.remember(test)
        precondition(sampler.tests.isEmpty)
        test.end(id)
        sampler.remember(test)
        let a = sampler.begin(.hauhau9)
        sampler.end(a,.memory,firstToken:1.75)
        sampler.mark(.connection,.denied)
        let preview = LabDiagnosticReport(sampler)
        let bytes = try preview.encoded()
        let root = try JSONSerialization.jsonObject(with:bytes) as! [String:Any]
        precondition(Set(root.keys) == ["schema","checks","observations"])
        let checks = root["checks"] as! [[String:Any]]
        precondition(checks.count == 2 && checks.allSatisfy{ Set($0.keys) == ["step","status","milliseconds"] })
        let rows = root["observations"] as! [[String:Any]]
        let known:Set<String> = ["engine","code","milliseconds","firstTokenMS","beforeMiB","peakMiB","afterMiB","lowestAvailableMiB","warnings","samples"]
        precondition(rows.count == 2 && Set(rows[1].keys) == known)
        precondition(rows[1]["firstTokenMS"] as? Int == 1750 && rows[1]["code"] as? String == "memory")
        precondition(rows.allSatisfy{ Set($0.keys).isSubset(of:known) })
        let allowed:Set<String> = ["tools","passed","model","failed","connection","denied","hauhau9","memory"]
        for object in rows + checks {
            for value in object.values {
                if let v = value as? String { precondition(allowed.contains(v)) }
                else { precondition(value is NSNumber) }
            }
        }
        let text = String(decoding:bytes,as:UTF8.self)
        precondition(!text.contains(id.uuidString) && !text.contains(a.uuidString))
        sampler.clear()
        let unchanged = try preview.encoded()
        precondition(unchanged == bytes && sampler.tests.isEmpty && sampler.rows.isEmpty)
        print("PASS report · field and value allowlists, no IDs, unchanged preview, clear and current run isolation")
    }
}
