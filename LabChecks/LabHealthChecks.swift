import Foundation

@main struct LabHealthChecks {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        func probes() throws -> Set<String> {
            Set(try fm.contentsOfDirectory(atPath: fm.temporaryDirectory.path).filter { $0.hasPrefix("LabHealth-") })
        }
        let before = try probes()
        try await LabHealthProbe.memory()
        try await LabHealthProbe.tools()
        let after = try probes()
        precondition(before == after)
        let interrupted = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            try await LabHealthProbe.memory()
        }
        do { try await interrupted.value; fatalError("cancelled probe completed") } catch is CancellationError {}
        let cleaned = try probes()
        precondition(before == cleaned)
        print("PASS LabHealth • isolated memory, scope, SQLite reopen, verified local calculator and cleanup")
    }
}
