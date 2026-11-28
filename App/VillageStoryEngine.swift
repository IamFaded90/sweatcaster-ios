import JavaScriptCore
import SwiftUI

/// Bundled stories only. JavaScriptCore receives no network, file or native tool bridge.
@MainActor final class VillageStoryEngine: ObservableObject {
    @Published private(set) var record: VillageStoryRecord?
    @Published var notice: String?
    private var context: JSContext?
    private let store = VillageStoryRecord.Store()
    private var opened = false

    func load() {
        guard !opened else { return }; opened = true
        do {
            guard let saved = try store.load() else { return }
            try restore(saved); record = saved
        } catch { notice = "Historien kunne ikke åbnes. Den gemte fil er bevaret. Prøv igen eller vælg en ny historie." }
    }

    func retry() { opened = false; notice = nil; load() }

    func start(_ story: VillageStoryID, cast: [VillageStoryRecord.Resident]) {
        guard cast.count == 3 else { return }
        let previous = record
        do {
            try prepare()
            let beat = try decode(call("start", arguments: [try source(story), cast.map(\.name)]))
            let next = VillageStoryRecord(story: story, cast: cast, beat: beat)
            try store.save(next); record = next; notice = nil
        } catch {
            if let previous { try? restore(previous) }
            notice = "Historien kunne ikke startes og gemmes. Prøv igen."
        }
    }

    func choose(_ choice: VillageStoryBeat.Choice) {
        guard var next = record, next.beat.choices.contains(choice) else { return }
        let previous = next
        do {
            next.advance(to: try decode(call("choose", arguments: [choice.index])))
            try store.save(next); record = next; notice = nil
        } catch {
            do { try restore(previous) }
            catch { context = nil }
            notice = "Valget kunne ikke gemmes. Din senest gemte scene er bevaret."
        }
    }

    private func prepare() throws {
        guard let context = JSContext() else { throw CocoaError(.coderReadCorrupt) }
        for file in ["ink", "bridge"] {
            context.exception = nil
            guard let url = Bundle.main.url(forResource: file, withExtension: "js", subdirectory: "Village/story")
                ?? Bundle.main.url(forResource: file, withExtension: "js", subdirectory: "story") else {
                throw CocoaError(.fileNoSuchFile)
            }
            context.evaluateScript(try String(contentsOf: url, encoding: .utf8))
            guard context.exception == nil else { throw CocoaError(.coderReadCorrupt) }
        }
        self.context = context
    }

    private func source(_ story: VillageStoryID) throws -> String {
        guard let url = Bundle.main.url(forResource: story.rawValue, withExtension: "json", subdirectory: "Village/story")
            ?? Bundle.main.url(forResource: story.rawValue, withExtension: "json", subdirectory: "story") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func call(_ method: String, arguments: [Any]) throws -> JSValue {
        guard let context else { throw CocoaError(.coderReadCorrupt) }
        context.exception = nil
        guard let bridge = context.objectForKeyedSubscript("FadedVillageStory"),
              let result = bridge.invokeMethod(method, withArguments: arguments),
              context.exception == nil, !result.isUndefined else { throw CocoaError(.coderReadCorrupt) }
        return result
    }

    private func decode(_ value: JSValue) throws -> VillageStoryBeat {
        guard let text = value.toString(), let data = text.data(using: .utf8) else { throw CocoaError(.coderReadCorrupt) }
        let beat = try JSONDecoder().decode(VillageStoryBeat.self, from: data)
        try beat.validate()
        return beat
    }

    private func restore(_ record: VillageStoryRecord) throws {
        try prepare()
        _ = try call("resume", arguments: [try source(record.story), record.beat.state])
    }
}
