import Foundation

/// A small, checked tool vocabulary. Model output can never name files or run code.
struct GamingEditPlan: Codable, Equatable {
    var trimStart: Double
    var trimEnd: Double
    var slowLast: Double
    var slowRate: Double
    var gameVolume: Double
    var musicVolume: Double
    var useMusic: Bool
    var question: String

    struct Segment: Equatable {
        let start: Double
        let length: Double
        let rate: Double
        var renderedLength: Double { length / rate }
    }
    enum Failure: LocalizedError {
        case invalid, unsupported(String)
        var errorDescription: String? {
            switch self {
            case .invalid: "Forslaget indeholdt ugyldige klippetider eller lydniveauer. Intet er ændret. Prøv at beskrive ændringen igen."
            case .unsupported(let text): text
            }
        }
    }
    static func initial(duration: Double) -> Self {
        .init(trimStart: 0, trimEnd: duration, slowLast: 0, slowRate: 0.5, gameVolume: 1, musicVolume: 0.6, useMusic: false, question: "")
    }
    static func decode(_ text: String, duration: Double) throws -> Self {
        var json = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasPrefix("```"), let start = json.firstIndex(of: "\n"), json.hasSuffix("```") {
            json = String(json[json.index(after: start)...].dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard json.utf8.count <= 8192, let data = json.data(using: .utf8),
              let result = try? JSONDecoder().decode(Self.self, from: data) else { throw Failure.invalid }
        if !result.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw Failure.unsupported(String(result.question.prefix(400)))
        }
        _ = try result.segments(duration: duration)
        return result
    }
    func segments(duration: Double) throws -> [Segment] {
        guard [duration, trimStart, trimEnd, slowLast, slowRate, gameVolume, musicVolume].allSatisfy(\.isFinite),
              duration > 0, trimStart >= 0, trimEnd <= duration + 0.001, trimEnd - trimStart >= 0.1,
              slowLast >= 0, slowLast <= trimEnd - trimStart,
              (0.25...1).contains(slowRate), (0...1).contains(gameVolume), (0...1).contains(musicVolume) else { throw Failure.invalid }
        let normal = trimEnd - trimStart - slowLast
        var parts: [Segment] = []
        if normal > 0 { parts.append(.init(start: trimStart, length: normal, rate: 1)) }
        if slowLast > 0 { parts.append(.init(start: trimEnd - slowLast, length: slowLast, rate: slowRate)) }
        return parts
    }
    var summary: String {
        var value = String(format: "Behold %.1f–%.1f sek.", trimStart, trimEnd)
        if slowLast > 0 { value += String(format: " Sidste %.1f sek. ved %.2f× hastighed.", slowLast, slowRate) }
        value += " Klippets lyd: \(Int(gameVolume * 100)) %."
        if useMusic { value += " Valgt musik: \(Int(musicVolume * 100)) %." }
        return value
    }
}

/// The vision model may nominate a sampled frame, but only measured video
/// times can determine a proposed edit range.
struct GamingHighlight: Equatable, Identifiable {
    let id: Int
    let frameTime: Double
    let observation: String
    let start: Double
    let end: Double

    var timeLabel: String { String(format: "%.1f–%.1f sek.", start, end) }

    enum Failure: LocalizedError {
        case invalidReply

        var errorDescription: String? {
            "Billedmodellen gav ikke et læsbart klipforslag. Prøv igen, eller vælg tiden selv i editoren."
        }
    }

    private struct Reply: Decodable {
        struct Moment: Decodable {
            let frame: Int
            let observation: String
        }
        let moments: [Moment]
    }

    static func sampleTimes(duration: Double) -> [Double] {
        guard duration.isFinite, duration >= 0.1 else { return [] }
        let count = Int(min(6, max(2, (duration / 2).rounded(.up))))
        return (0..<count).map { duration * ((Double($0) + 0.5) / Double(count)) }
    }

    static func decode(_ text: String, frames: [Int: Double], duration: Double) throws -> [Self] {
        var json = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasPrefix("```"), let start = json.firstIndex(of: "\n"), json.hasSuffix("```") {
            json = String(json[json.index(after: start)...].dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard duration.isFinite, duration >= 0.1, json.utf8.count <= 4_096,
              let reply = try? JSONDecoder().decode(Reply.self, from: Data(json.utf8)),
              reply.moments.count <= 6 else { throw Failure.invalidReply }
        var result: [Self] = []
        var used = Set<Int>()
        let span = min(7, duration)
        for moment in reply.moments {
            let observation = moment.observation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let time = frames[moment.frame], time.isFinite, (0..<duration).contains(time),
                  !observation.isEmpty, used.insert(moment.frame).inserted else { continue }
            let start = min(max(0, time - span / 2), duration - span)
            let end = min(duration, start + span)
            guard !result.contains(where: {
                min($0.end, end) - max($0.start, start) >= span * 0.85
            }) else { continue }
            result.append(.init(id: moment.frame, frameTime: time, observation: String(observation.prefix(180)),
                                start: start, end: end))
            if result.count == 3 { break }
        }
        if !reply.moments.isEmpty && result.isEmpty { throw Failure.invalidReply }
        return result
    }

    func plan(duration: Double, modifying previous: GamingEditPlan? = nil) throws -> GamingEditPlan {
        var edit = previous ?? .initial(duration: duration)
        edit.trimStart = start; edit.trimEnd = end; edit.slowLast = 0; edit.question = ""
        _ = try edit.segments(duration: duration)
        return edit
    }
}
