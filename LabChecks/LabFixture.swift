#if os(Linux) && LAB_CHAT_FIXTURE
import Foundation
import PhoneAgentCore

// Platform seams for Linux Chat tests. Forbid real model and file access.
// The separate LabRouterProbe exercises an actual local model.
protocol ObservableObject:AnyObject {}
@propertyWrapper struct Published<Value> { var wrappedValue:Value }
extension URL {
    static var applicationSupportDirectory: URL { FileManager.default.temporaryDirectory }
    func startAccessingSecurityScopedResource() -> Bool { false }
    func stopAccessingSecurityScopedResource() {}
}
extension AgentLanguage { static func checkedSpelling(for request:String) -> String? { nil } }
enum PhoneModelError: Error { case invalidBundle,contextLimit }
enum APIError: Error { case storage }
enum LocalComputeError: Error { case lowMemory }
enum LocalCompute { static let headroom: UInt64 = 0; static func didLoadModel() {} }
enum LabApple { static func review(_ prompt:String,_ rules:String) async throws -> String { fatalError() } }
enum PhoneModels {
    struct ChatExchange {
        let prompt:String
        let reply:String
        static func recent(_ history:[Self],for prompt:String) -> [Self] { history }
    }
}
struct GGUFPhoneModel:Sendable {
    let uuid:UUID
    let url:URL
    let bytes:Int64
    var memoryEstimateMiB:UInt64 { 4096 }
    static let prefix = "gguf:"
    var id:String { Self.prefix + uuid.uuidString }
    var name:String { url.lastPathComponent }
    var usesCompactQwenProfile:Bool { false }
    static let installed:[Self] = []
    static func installed(id:String) -> Self? { nil }
    static func path(for uuid:UUID) -> URL { fatalError() }
    static func importFile(_ file:URL) throws { fatalError() }
    func requiredMemoryMiB(taskMode:Bool) -> UInt64 { 4096 }
}
enum GGUFPhoneRuntime {
    static func routingMiB(for model: GGUFPhoneModel, taskMode: Bool) -> UInt64 {
        model.requiredMemoryMiB(taskMode: taskMode)
    }
    struct Report { let firstToken:Double; let tokensPerSecond:Double; let reachedLimit:Bool; let reply:String }
    enum Failure:Error { case memoryPressure,thermalPressure,unsupportedModel }
    static func releaseIdleWeights() {}
    static func forgetProfile(for modelID:String) {}
    @MainActor static var fixture: ((String) -> String)?
    @MainActor static func generate(_ model:GGUFPhoneModel,prompt:String,instructions:String,history:[PhoneModels.ChatExchange],
            maximumTokens:Int32,taskContext:Bool,objectReply:Bool,reuseWeights:Bool,recordProfile:Bool,
            update:@escaping @MainActor (String) -> Void) async throws -> Report {
        guard let fixture else { fatalError("Unexpected local generation") }
        return Report(firstToken:0,tokensPerSecond:0,reachedLimit:false,reply:fixture(prompt))
    }
}
#endif
