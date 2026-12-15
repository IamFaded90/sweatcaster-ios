// Linux XCTest only. SwiftUI and Combine are unavailable in the test container.
// Leave observation to iOS. Never fall back to real app storage in these tests.
protocol ObservableObject: AnyObject {}
@propertyWrapper struct Published<Value> { var wrappedValue: Value }
enum ScenePhase { case active, inactive, background }

enum MigratedAppData {
    @MainActor static var shared: any VillageBotRepository {
        fatalError("Village tests must provide an isolated repository")
    }
}

import Synchronization

enum AppDiagnostics {
    private static let mismatches = Mutex(0)
    static var expectedStateMismatches: Int {
        get { mismatches.withLock { $0 } }
        set { mismatches.withLock { $0 = newValue } }
    }

    static func record(_ error: Error) {
        if case DecodingError.typeMismatch(_, let context) = error,
           context.codingPath.map({ $0.stringValue }) == ["states"] {
            let expected = mismatches.withLock { remaining in
                guard remaining > 0 else { return false }
                remaining -= 1
                return true
            }
            if expected { return }
        }
        fatalError("Unexpected village diagnostics in tests: \(error)")
    }
}
