import Foundation
#if canImport(UIKit)
import AVFAudio
import Combine
import SwiftUI
import PhoneAgentCore

struct LabVoiceRequest: Identifiable {
    let id: UUID
    let owner: UUID
    let text: String
    let voice: LabVoiceSettings
    let studio: Bool
    let token = UUID()
}

struct LabVoiceTake: Identifiable {
    let id: UUID
    let name: String
    let audio: Data
    let seconds: Double
}

@MainActor final class LabMouthMeter: ObservableObject {
    @Published fileprivate(set) var opening = 0.0
}

struct LabSpeakingPortrait: View {
    @ObservedObject var meter: LabMouthMeter
    let bot: LabBot
    let mood: LabCompanion.Mood
    var animate = true
    var wake = false
    var body: some View {
        LabCompanion(look:bot.look,mood:bot.reaction(mood),animate:animate,appearance:bot.appearance,
                     mouthOpen:mood == .speaking ? meter.opening : nil,
                     variant:bot.mascotID, motion:bot.motionLevel, wake:wake && animate && bot.motionLevel > 0)
    }
}

@MainActor final class LabSpeech: ObservableObject {
    let meter = LabMouthMeter()
    @Published private(set) var active: UUID?
    @Published private(set) var playing = false
    @Published private(set) var finishedPlayback: UUID?
    @Published var consent: LabVoiceRequest?
    @Published var error: String?
    @Published var take: LabVoiceTake?
    private var job: Task<Void,Never>?
    private var player: AVAudioPlayer?
    private var ownsSession = false
    private var current: UUID?

    func toggle(_ item:AgentRecord,bot:LabBot,automatic:Bool = false) {
        if active == item.id { stop(); return }
        guard !automatic || bot.speech.readsNewAnswers else { return }
        request(id:item.id,bot:bot,text:LabSpeechText.clean(item.answer),voice:bot.speech,studio:false)
    }

    func request(id: UUID, bot: LabBot, text: String, voice: LabVoiceSettings, studio: Bool) {
        stop()
        error = nil
        let text = text.trimmingCharacters(in:.whitespacesAndNewlines)
        let request = LabVoiceRequest(id:id,owner:bot.id,text:text,voice:voice,studio:studio)
        do {
            let spoken = voice.choice.local ? LabPronunciation.read(text, language: voice.language) : text
            let parts = try LabVoicePlan.sections(spoken,kind:voice.choice.kind)
            if studio && parts.count > 1 { throw LabVoiceFailure.long }
            if voice.choice.local {
                start(request,parts:parts)
            } else {
                try check(request,bot:bot)
                consent = request
            }
        } catch { self.error = error.localizedDescription }
    }

    private func check(_ request: LabVoiceRequest,bot: LabBot) throws {
        guard bot.id == request.owner, bot.access.cloud, bot.access.services,
              request.voice.choice.kind == .eleven, !LabSkill.containsSecret(request.text)
        else { throw LabVoiceFailure.restricted }
    }

    func approve(_ request: LabVoiceRequest,bot: LabBot,voice: LabVoiceSettings) {
        guard consent?.token == request.token else { return }
        consent = nil
        do {
            try check(request,bot:bot)
            guard request.voice == voice else { throw LabVoiceFailure.unavailable }
            start(request,parts:[request.text])
        } catch { self.error = error.localizedDescription }
    }

    func replay(_ bytes: Data, id:UUID, owner:UUID, rate:Double = 1) {
        stop()
        error = nil
        start(LabVoiceRequest(id:id,owner:owner,text:"",voice:LabVoiceSettings(rate:rate),studio:false),
              parts:[""],bytes:bytes)
    }

    func stop() {
        consent = nil
        finishedPlayback = nil
        job?.cancel()
        finish()
    }

    private func finish() {
        current = nil
        player?.stop()
        player = nil
        if ownsSession {
            try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
            ownsSession = false
        }
        active = nil
        playing = false
        meter.opening = 0
        job = nil
    }

    private func start(_ request: LabVoiceRequest,parts:[String],bytes:Data? = nil) {
        current = request.token
        active = request.id
        job = Task { [weak self] in
            guard let self else { return }
            defer { if current == request.token { finish() } }
            #if canImport(UIKit)
            let engine: LabObservation.Engine? = bytes != nil ? nil :
                (request.voice.choice.kind == .system ? .systemVoice : (request.voice.choice.kind == .eleven ? .eleven : nil))
            let span = engine.map { LabMetrics.shared.begin($0) }
            defer {
                if let span {
                    LabMetrics.shared.end(span,Task.isCancelled ? .cancelled : (finishedPlayback == request.id ? .ok : .failed))
                }
            }
            #endif
            do {
                let start = ProcessInfo.processInfo.systemUptime
                for (offset,part) in parts.enumerated() {
                    try Task.checkCancellation()
                    let audio: Data
                    if let bytes { audio = bytes }
                    else { audio = try await Self.render(request,part) }
                    #if canImport(UIKit)
                    // Free the neural weights while the final clip plays. The next
                    // model selection already needs the real available RAM figure.
                    if !request.studio, offset + 1 == parts.count,
                       [.clone,.supertonic,.pico,.pocket].contains(request.voice.choice.kind) {
                        await LabVoiceGate.releaseIfIdle()
                    }
                    #endif
                    try Task.checkCancellation()
                    guard current == request.token else { return }
                    let output = try AVAudioPlayer(data:audio)
                    guard output.duration > 0 else { throw LabVoiceFailure.corrupt }
                    let session = AVAudioSession.sharedInstance()
                    if !ownsSession {
                        try session.setCategory(.playback,mode:.spokenAudio)
                        try session.setActive(true)
                        ownsSession = true
                    }
                    player = output
                    output.enableRate = true
                    output.rate = request.voice.playbackRate
                    output.isMeteringEnabled = true
                    guard output.prepareToPlay(),output.play() else { throw LabVoiceFailure.playback }
                    playing = true
                    if request.studio {
                        take = LabVoiceTake(id:request.id,name:request.voice.choice.name,audio:audio,
                                            seconds:ProcessInfo.processInfo.systemUptime-start)
                    }
                    while output.isPlaying {
                        try Task.checkCancellation()
                        output.updateMeters()
                        meter.opening = LabVoicePlan.mouth(decibels:Double(output.averagePower(forChannel:0)))
                        try await Task.sleep(for:.milliseconds(50))
                    }
                    try Task.checkCancellation()
                    guard current == request.token else { return }
                    meter.opening = 0
                    player = nil
                    playing = false
                }
                if current == request.token && !Task.isCancelled { finishedPlayback = request.id }
            } catch {
                if !Task.isCancelled, current == request.token {
                    self.error = (error as? LocalizedError)?.errorDescription ?? LabVoiceFailure.playback.localizedDescription
                }
            }
        }
    }

    private static func render(_ request:LabVoiceRequest,_ text:String) async throws -> Data {
        let v = request.voice
        switch v.choice.kind {
        case .system:
            let utterance = AVSpeechUtterance(string:text)
            let voice = v.choice.id.isEmpty ? AVSpeechSynthesisVoice(language:v.language) : AVSpeechSynthesisVoice(identifier:v.choice.id)
            guard let voice else { throw LabVoiceFailure.unavailable }
            utterance.voice = voice
            utterance.pitchMultiplier = v.pitchMultiplier
            return try await LabSystemSpeechAudio.render(utterance)
        case .pocket: return try await LabPicoPack.pocket.audio(v,text:text)
        case .pico: return try await LabPicoPack.shared.audio(v,text:text)
        case .clone: return try await LabClone.audio(owner:request.owner,id:v.choice.id,text:text,language:v.language,style:v.style)
        case .supertonic: return try await LabSuper.audio(id:v.choice.id,text:text,language:v.language)
        case .eleven: return try await LabEleven.audio(owner:request.owner,id:v.choice.id,text:text)
        }
    }
}

struct LabVoiceConsent: View {
    @ObservedObject var speech: LabSpeech
    let request: LabVoiceRequest
    let bot: LabBot
    let voice: LabVoiceSettings
    var body: some View {
        NavigationStack {
            VStack(alignment:.leading,spacing:16) {
                Label(request.voice.choice.name,systemImage:"waveform").font(.headline)
                Text("Kun teksten herunder sendes til ElevenLabs. Det kræver internet og kan koste credits. Du godkender én oplæsning.")
                ScrollView {
                    Text(verbatim:request.text).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                }.padding().labGlass(in:RoundedRectangle(cornerRadius:16))
                Button("Send \(request.text.count) tegn til ElevenLabs") {
                    speech.approve(request,bot:bot,voice:voice)
                }.buttonStyle(.borderedProminent).controlSize(.large)
            }.padding()
            .navigationTitle("Godkend oplæsning").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Annuller") { speech.consent = nil } } }
        }.preferredColorScheme(.dark)
    }
}

extension View {
    func voiceEvents(_ speech:LabSpeech) -> some View {
        onReceive(NotificationCenter.default.publisher(for:AVAudioSession.interruptionNotification).receive(on:DispatchQueue.main)) { event in
            if (event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue {
                speech.stop()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for:AVAudioSession.routeChangeNotification).receive(on:DispatchQueue.main)) { event in
            if (event.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                speech.stop()
            }
        }
    }
}
#endif

// Adapted from SwiftKilde/Sources/AgentKerne/LokalTale.swift. Limit stage
// directions to known audio annotations so links and bracketed facts remain.
enum LabSpeechText {
    private static let taetSkrift = #"[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}\p{sc=Thai}\p{sc=Lao}\p{sc=Myanmar}\p{sc=Khmer}]"#
    private static func taetOvergang(_ venstre: String, _ hoejre: String) -> Bool {
        let tegn = "(?:" + taetSkrift + #"[\p{M}]*|[\u3000-\u303f\uff01-\uff60])"#
        return venstre.range(of: tegn + "$", options: .regularExpression) != nil
            && hoejre.range(of: "^" + tegn, options: .regularExpression) != nil
    }
    static func clean(_ tekst:String) -> String {
        let note = try! NSRegularExpression(pattern: #"(?i)\s*(?:\[(?:latter|musik|pause|suk|laughs|sighs)\](?!\()\s*)+"#)
        let fund = note.matches(in: tekst, range: NSRange(tekst.startIndex..., in: tekst))
        var svar = ""
        var start = tekst.startIndex
        for match in fund {
            guard let interval = Range(match.range, in: tekst) else { continue }
            svar += tekst[start..<interval.lowerBound]
            start = interval.upperBound
            let a = String(tekst[..<interval.lowerBound].suffix(8))
            let b = String(tekst[start...].prefix(8))
            guard let foer = a.last, let efter = b.first else { continue }
            if !".,!?;:)]}…、。」』！），：；？".contains(efter),
               !"([{「『（".contains(foer), !taetOvergang(a,b) { svar += " " }
        }
        svar += tekst[start...]
        return svar.split(whereSeparator:{ $0.isWhitespace }).joined(separator:" ")
    }
}
