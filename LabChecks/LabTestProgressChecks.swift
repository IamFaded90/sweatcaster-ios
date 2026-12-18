import Foundation

@main struct LabTestProgressChecks {
    static func main() {
        var test = LabTestProgress()
        let id = test.begin()!
        precondition(test.begin() == nil && test.finishedCount == 0)
        test.record(id,.tools,.passed,0.250)
        test.record(id,.voice,.running)
        test.end(id)
        precondition(!test.active && test.finishedCount == 2 && test.results[.voice]?.status == .stopped)
        precondition(test.results[.tools]?.milliseconds == 250)
        let next = test.begin()!
        precondition(!test.record(id,.voice,.passed) && test.results.isEmpty)
        test.end(id)
        precondition(test.active)
        test.record(next,.model,.failed,.infinity)
        test.end(next)
        precondition(test.results[.model]?.milliseconds == 0)
        precondition(LabTestProgress.matched(" 42\n",value:42))
        for bad in ["42 og 11","142","4+38 = 42","", "1.42"] {
            precondition(!LabTestProgress.matched(bad,value:42))
        }
        print("PASS Testcenter · isolated run, stop, late callback, timing limits and strict answer comparison")
    }
}
