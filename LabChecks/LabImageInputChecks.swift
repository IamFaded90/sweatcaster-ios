import Foundation

@main struct LabImageInputChecks {
    static func main() throws {
        try LabImageLimits.check(width: 8064, height: 6048)
        try LabImageLimits.check(width: 10_000, height: 5000)
        try LabImageLimits.check(width: 16_000, height: 1)
        try LabImageLimits.check(width: 1000, height: 1000, fileBytes: 32 * 1_048_576)
        for (w, h, count) in [(0,1,1), (12,0,1), (-1,3,200), (16_001,400,1),
                              (10_000,5100,2), (Int.max,Int.max,1), (1,1,0), (1,1,32 * 1_048_576 + 1)] {
            precondition((try? LabImageLimits.check(width: w, height: h, fileBytes: count)) == nil)
        }
        let text = try LabImageLimits.text(["  Æble \n", " ", "Pris 60.000 kr. "])
        precondition(text == "Æble\nPris 60.000 kr.")
        precondition((try? LabImageLimits.text([])) == nil)
        precondition((try? LabImageLimits.text(["\n"," "])) == nil)
        let full = String(repeating: "ø", count: 16_000)
        precondition((try? LabImageLimits.text([full])) == full)
        precondition((try? LabImageLimits.text([full,"x"])) == nil)
        let almost = String(repeating: "a", count: 31_997)
        precondition((try? LabImageLimits.text([almost, "å"])) == almost + "\nå")
        precondition((try? LabImageLimits.text([almost, "åx"])) == nil)
        print("PASS image limits, Danish text, empty OCR, UTF-8 length and page boundaries")
    }
}
