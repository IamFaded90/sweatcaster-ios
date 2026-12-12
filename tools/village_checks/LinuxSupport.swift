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

enum AppDiagnostics {
    static func record(_ error: Error) {
        fatalError("Unexpected village diagnostics in tests: \(error)")
    }
}
