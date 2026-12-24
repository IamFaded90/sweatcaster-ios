import CoreTransferable
import CoreImage
import Foundation
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// Keep the source photo and its edits separate. A new rendition always starts
// from the one local copy, never from a previously cropped or enhanced preview.
struct InstagramPhotoEdit: Codable, Equatable, Sendable {
    enum Format: String, Codable, CaseIterable, Sendable {
        case fit = "Hele fotoet", card = "Portræt", square = "Kvadrat"
    }
    enum Finish: String, Codable, CaseIterable, Sendable {
        case natural = "Original", bright = "Lysere", crisp = "Klarhed"
    }
    var format = Format.fit
    var finish = Finish.natural
    var quarterTurns = 0

    func layout(width: Int, height: Int) -> (canvas: CGSize, frame: CGRect)? {
        // SwiftKilde/SelectedResources.AgentImage.dimensions. Check the
        // product via division before decoding a potentially enormous photo.
        guard width > 0, height > 0, width <= 120_000_000 / height, (0...3).contains(quarterTurns) else { return nil }
        let w = CGFloat(quarterTurns % 2 == 0 ? width : height)
        let h = CGFloat(quarterTurns % 2 == 0 ? height : width)
        let outputWidth = min(1080, max(320, w))
        let ratio: CGFloat
        switch format {
        case .fit: ratio = min(1.91, max(0.8, w / h))
        case .card: ratio = 0.8
        case .square: ratio = 1
        }
        let outputHeight = min(floor(outputWidth / 0.8), max(ceil(outputWidth / 1.91), (outputWidth / ratio).rounded()))
        let scale = format == .fit ? min(outputWidth / w, outputHeight / h) : max(outputWidth / w, outputHeight / h)
        let frame = CGRect(x: (outputWidth - w * scale) / 2, y: (outputHeight - h * scale) / 2,
                           width: w * scale, height: h * scale)
        return (CGSize(width: outputWidth, height: outputHeight), frame)
    }
}

struct InstagramCopy: Decodable, Equatable {
    let title: String
    let caption: String
    let hashtags: [String]

    static func tags(_ raw: String) -> [String] {
        var seen = Set<String>()
        return raw.split { $0.isWhitespace || $0 == "," || $0 == "#" }.compactMap { token in
            let value = String(token).precomposedStringWithCanonicalMapping
            guard !value.isEmpty, seen.insert(value.lowercased()).inserted else { return nil }
            return "#" + value
        }
    }

    static func valid(_ tags: [String]) -> Bool {
        tags.count <= 5 && tags.allSatisfy {
            $0.range(of: #"^#[\p{L}\p{N}_]+$"#, options: .regularExpression) != nil
        }
    }

    // Kilde/AgentVaerktoej.tjekOpgave + kald. Limit both the source and
    // response and accept only a copy proposal. Nothing here can call tools.
    static func parse(_ raw: String, evidence: String) -> Self? {
        guard raw.utf8.count <= 12_000, let first = raw.firstIndex(of: "{"), let last = raw.lastIndex(of: "}"),
              first < last, let copy = try? JSONDecoder().decode(Self.self, from: Data(raw[first...last].utf8)) else { return nil }
        let title = copy.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let caption = copy.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        // A card number is not a hashtag. XXS sometimes turns "51/64" into
        // "#5164". Keep usable tags and validate all numbers in prose below.
        func compact(_ text: String) -> String {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "da_DK"))
                .filter { $0.isLetter }
        }
        let source = compact(evidence)
        let hashtags = tags(copy.hashtags.joined(separator: " ")).filter {
            let word = compact($0)
            return word.count >= 2 && !$0.contains(where: \.isNumber) && source.contains(word)
        }
        let rendered = [title, caption, hashtags.joined(separator: " ")].joined(separator: "\n\n")
        guard !title.isEmpty, title.count <= 100, !caption.isEmpty, !hashtags.isEmpty,
              valid(hashtags), rendered.unicodeScalars.count <= 2_200,
              !rendered.contains("\0"), !rendered.contains("://"), !rendered.contains("@"),
              !title.contains("#"), !caption.contains("#") else { return nil }
        let numbers = Set(evidence.split { !$0.isNumber })
        guard rendered.split(whereSeparator: { !$0.isNumber }).allSatisfy({ numbers.contains($0) }) else { return nil }
        return Self(title: title, caption: caption, hashtags: hashtags)
    }
}

struct AgentInstagramDraft: Equatable, Codable {
    var caption = ""
    var imageURL = ""
    var hasPhoto = false
    var subject = ""
    var headline: String?
    var hashtags: String?
    var edit: InstagramPhotoEdit?
    var photoRevision: UUID?
    var requestedUsername: String?
    var approvedPC: String?
    var approvedAccount: String?
    var approvedUsername: String?
    var timing: AgentInstagramTiming?
    var scheduledJob: AgentInstagramJob?

    var tags: [String] { InstagramCopy.tags(hashtags ?? "") }
    var contents: String {
        [headline ?? "", caption, tags.joined(separator: " ")]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
    var validText: Bool {
        InstagramCopy.valid(tags) && contents.unicodeScalars.count <= 2_200 && !contents.contains("\0")
    }
    func matches(username: String) -> Bool {
        [approvedUsername, requestedUsername].compactMap { $0 }.allSatisfy {
            $0.caseInsensitiveCompare(username) == .orderedSame
        }
    }
}

struct InstagramReportTarget: Decodable, Equatable {
    let recipient: String
    let binding: String
}

// Immutable snapshot shown at the confirmation step. A change to any field
// invalidates consent, including a photo replacement with the same caption.
struct InstagramReview: Equatable {
    let owner: UUID
    let turn: UUID
    let pc: String
    let account: String
    let username: String
    let draft: AgentInstagramDraft
    let photo: Data?
    var reportTarget: InstagramReportTarget? = nil

    var valid: Bool {
        !pc.isEmpty && !account.isEmpty && !username.isEmpty && draft.matches(username: username)
            && draft.validText && draft.scheduledJob == nil
            && (draft.timing == nil || draft.hasPhoto)
            && (draft.approvedPC == nil || draft.approvedPC == pc)
            && (draft.approvedAccount == nil || draft.approvedAccount == account)
            && (draft.timing?.notifyEmail == true
                ? (draft.timing?.followUp != nil && reportTarget?.binding.count == 64 && reportTarget?.recipient.isEmpty == false)
                : reportTarget == nil)
            && (draft.hasPhoto ? photo?.isEmpty == false && draft.imageURL.isEmpty : photo == nil && !draft.imageURL.isEmpty)
    }
}

struct AgentInstagramPlanChange: Equatable {
    let id = UUID()
    let turn: UUID
    let timing: AgentInstagramTiming
}

enum AgentInstagramIntent {
    static func match(_ text: String) -> AgentChatAction.Kind? {
        guard text.contains("instagram") else { return nil }
        let beginning = #"^(?:(?:kan|vil) du (?:godt )?(?:lige )?)?"#
        func matches(_ pattern: String) -> Bool {
            text.range(of: beginning + pattern, options: .regularExpression) != nil
        }
        let instruction = text.components(separatedBy: "med teksten").first ?? text
        guard !matches(#"(?:hvordan|hvorfor|hvornår|forklar|hvad er|oversæt|citer)\b"#),
              instruction.range(of: #"\b(?:ikke|aldrig|lad være med at|undlad at)\b"#, options: .regularExpression) == nil else { return nil }
        if matches(#"(?:vis(?: mig)?|tjek|åbn) (?:mine |dine )?(?:(?:planlagte )?instagram[ -]?(?:planer|opslag|rapporter)|planlagte opslag på instagram)\b"#) {
            return .instagramPlans
        }
        // A login request opens this bot's connection choices only. Never
        // start a browser from chat text or treat the request as an approval.
        if matches(#"(?:(?:jeg vil|jeg skal|jeg vil gerne) )?(?:log(?:ge)? (?:mig )?(?:ind (?:på |hos )?|på )|forbind(?:e)? |tilslut(?:te)? )(?:(?:min|din|en) )?instagram(?:[ -]?(?:konto|profil)(?:en)?)?\b"#) {
            return .instagramPost
        }
        if matches(#"planlæg(?:ge)? (?:et |mit )?(?:instagram[ -]?opslag|opslag på instagram)\b"#) { return .instagramPost }
        if matches(#"(?:(?:jeg (?:vil|skal|ønsker)\b|du (?:skal|må)\b|(?:opret|lav|find) (?:mig )?en (?:bot|agent)\b).{0,110})?(?:styr(?:e)?|pas(?:se)?|administr[eé]r(?:e)?|overtag(?:e)?|håndt[eé]r(?:e)?|stå for|tag(?:e)? dig af)\b.{0,75}\binstagram(?:[ -]?(?:konto|profil)(?:en)?)?\b"#)
            || matches(#"(?:redig[eé]r\w*|klargør\w*|lav\w*|forbered\w*|skriv\w*|post\w*|udgiv\w*|del\w*|brug)\b.{0,80}\b(?:foto\w*|billed\w*|opslag\w*|hashtags?|titel)\b.{0,50}\binstagram\b"#) {
            return .instagramPost
        }
        if matches(#"(?:opret(?:te)?|lav(?:e)?|åbn(?:e)?) (?:dig )?(?:(?:en|din(?: egen)?) )?(?:instagram[ -]?konto|(?:konto|profil) (?:til dig selv )?på instagram|instagram[ -]?profil)\b"#)
            || matches(#"(?:tilmeld(?:e)? dig|skriv(?:e)? dig op) (?:på |hos )?(?:https://(?:www\.)?)?instagram(?:\.com(?:/|$)|$)"#) {
            return .instagramAccount
        }
        if matches(#"(?:lav(?:e)?|skriv(?:e)?|opret(?:te)?|forbered(?:e)?|udgiv(?:e)?|post(?:e)?|del(?:e)?) (?:(?:et|dit|en|din) )?(?:instagram[ -]?(?:opslag|post|kladde)|(?:opslag|billede|foto|billedet|fotoet) (?:til |på )instagram)\b"#)
            || matches(#"(?:post(?:e)?|udgiv(?:e)?|del(?:e)?) på instagram\b"#) {
            return .instagramPost
        }
        return nil
    }

    static func draft(from prompt: String) -> AgentInstagramDraft {
        var draft = AgentInstagramDraft()
        if let literal = prompt.range(of: #"(?i)\b(?:med (?:billed)?teksten\s*:?\s*|(?:billedtekst|tekst)\s*:\s*)"#,
                                      options: .regularExpression) {
            let value = prompt[literal.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
            draft.caption = value
        } else if let subject = prompt.range(of: #"(?i)\b(?:om|med billeder af|(?:post|del|udgiv)(?:e)? (?:billeder |fotos? )?af)\s+"#, options: .regularExpression) {
            draft.subject = String(prompt[subject.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let command = prompt.components(separatedBy: "med teksten").first ?? prompt
        if let match = command.range(of: #"(?i)\b(?:instagram(?:[ -]?(?:konto|profil))?|konto(?:en)?|profil(?:en)?)\s+@[a-z0-9._]{1,30}\b"#, options: .regularExpression) {
            draft.requestedUsername = command[match].split(separator: "@").last.map(String.init)
        }
        if let plan = AgentInstagramTiming.requested(in: prompt) { draft.timing = plan }
        return draft
    }

    @MainActor static func mediaURL(_ value: String) -> URL? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= 2048, let url = AgentSignupPage.siteURL(text),
              text.lowercased().hasPrefix("https://"), url.fragment == nil,
              let host = url.host?.lowercased(), !host.hasSuffix(".local") else { return nil }
        return url
    }
}

@MainActor struct AgentInstagramAccount: View {
    let api: LiveAPI?
    let bot: VillageBot
    let next: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Brug \(bot.name)s e-mail. Du vælger brugernavn og godkender kontoen hos Instagram.")
            if let api {
                DisclosureGroup("Hent agentens e-mail") {
                    AgentEmailCard(api: api, bot: bot, request: .address, prompt: "Vis din e-mail")
                }
            } else { FadedDetailText("Forbind PC’en for at hente agentens adresse.") }
            Link("Opret konto hos Instagram", destination: URL(string: "https://www.instagram.com/accounts/emailsignup/")!)
            FadedDetailText("Skift kontoen til en professionel konto hos Instagram. Derefter kan du forbinde den, når du laver det første opslag.")
            Button("Lav første Instagram-opslag", systemImage: "camera", action: next)
        }
    }
}

struct AgentInstagramPhoto: Transferable, Sendable {
    let jpeg: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            try autoreleasepool { try normalized(CGImageSourceCreateWithURL(file.file as CFURL, nil)) }
        }
    }

    static func prepare(_ data: Data) async throws -> Self {
        let task = Task.detached(priority: .userInitiated) {
            try autoreleasepool { try normalized(CGImageSourceCreateWithData(data as CFData, nil)) }
        }
        return try await task.value
    }

    // Adapted from SwiftKilde/SelectedResources.AgentImage.fit. Apply EXIF
    // orientation once and encode fresh pixels, without location/EXIF data.
    private static func normalized(_ source: CGImageSource?) throws -> Self {
        guard let source,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              InstagramPhotoEdit().layout(width: width, height: height) != nil,
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2048,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(destination, thumb, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(destination), output.length <= 4_194_304 else { throw LocalFileStore.Failure.tooLarge }
        return Self(jpeg: output as Data)
    }

    static func render(_ original: Data, edit: InstagramPhotoEdit) async throws -> Data {
        let task = Task.detached(priority: .userInitiated) {
            try autoreleasepool { () throws -> Data in
                guard original.count <= 4_194_304, let image = CIImage(data: original),
                      let layout = edit.layout(width: Int(image.extent.width), height: Int(image.extent.height)) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let orientations: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
                var result = image.oriented(orientations[edit.quarterTurns])
                switch edit.finish {
                case .natural: break
                case .bright: result = result.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.38])
                case .crisp:
                    result = result.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.06])
                        .applyingFilter("CISharpenLuminance", parameters: [kCIInputSharpnessKey: 0.32])
                }
                guard let rendered = CIContext(options: [.cacheIntermediates: false]).createCGImage(result, from: result.extent)
                    else { throw CocoaError(.fileReadCorruptFile) }
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                let output = UIGraphicsImageRenderer(size: layout.canvas, format: format).jpegData(withCompressionQuality: 0.90) { ctx in
                    UIColor(white: 0.09, alpha: 1).setFill()
                    ctx.fill(CGRect(origin: .zero, size: layout.canvas))
                    UIImage(cgImage: rendered).draw(in: layout.frame)
                }
                guard !output.isEmpty, output.count <= 4_194_304 else { throw LocalFileStore.Failure.tooLarge }
                return output
            }
        }
        let result = try await task.value
        try Task.checkCancellation()
        return result
    }

    static func cropRect(_ size: CGSize) -> CGRect {
        let width = min(size.width, floor(size.height * 1.91))
        let height = min(size.height, floor(size.width / 0.8))
        return CGRect(x: floor((size.width - width) / 2), y: floor((size.height - height) / 2), width: width, height: height)
    }
}

@MainActor struct AgentInstagramPost: View {
    private struct Account: Decodable {
        let connected: Bool
        let accountID, username: String?
    }
    private struct WindowsLogin: Decodable {
        let requested: Bool
        let browser: String
        let botID: UUID
    }
    struct Receipt: Decodable {
        let published: Bool
        let mediaID, state: String?
        var confirmed: Bool { published && (state == "published" || mediaID?.isEmpty == false) }
    }
    private struct Submission: Encodable {
        let id: UUID
        let accountID, caption: String
        let approved = true
        let imageURL: String?
        let image_jpeg: Data?
        let publishAt, followUpAt: TimeInterval?
        let notifyEmail: Bool?
        let mailBinding: String?
    }

    let api: LiveAPI?
    let bot: VillageBot
    let id: UUID
    let destination: String
    let suggest: (String, Bool) async throws -> String
    let store: (AgentInstagramDraft?) -> Bool
    let newDraft: () -> Void
    let published: (String) -> Void
    let requestedPlan: AgentInstagramPlanChange?
    let planApplied: () -> Void
    @State private var draft: AgentInstagramDraft
    @State private var picker: PhotosPickerItem?
    @State private var original: Data?
    @State private var jpeg: Data?
    @State private var preview: UIImage?
    @State private var review: InstagramReview?
    @State private var reportTarget: InstagramReportTarget?
    @State private var proposal: InstagramCopy?
    @State private var deletion = false
    @State private var removingPhoto = false
    @State private var finished = false
    @State private var analyzing = false
    @State private var processing: Task<Void, Never>?
    @State private var account: Account?
    @State private var state: String?
    @State private var notice: String?
    @State private var busy = false
    @State private var preparingPhoto = false
    @State private var confirming = false
    @State private var cancelling = false
    @State private var releasing = false
    @State private var showingLink = false
    @State private var refresh = 0
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase

    init(api: LiveAPI?, bot: VillageBot, id: UUID, prompt: String, draft: AgentInstagramDraft?, destination: String,
         suggest: @escaping (String, Bool) async throws -> String,
         requestedPlan: AgentInstagramPlanChange? = nil, planApplied: @escaping () -> Void = {},
         store: @escaping (AgentInstagramDraft?) -> Bool, newDraft: @escaping () -> Void, published: @escaping (String) -> Void) {
        self.api = api
        self.bot = bot
        self.id = id
        self.suggest = suggest
        self.store = store
        self.newDraft = newDraft
        self.destination = destination
        self.published = published
        self.requestedPlan = requestedPlan
        self.planApplied = planApplied
        let initial = draft ?? AgentInstagramIntent.draft(from: prompt)
        _draft = State(initialValue: initial)
        _showingLink = State(initialValue: !initial.imageURL.isEmpty)
    }

    private var targetName: String { draft.approvedUsername ?? account?.username ?? "" }
    private var agentQuery: [URLQueryItem] { [URLQueryItem(name: "bot_id", value: bot.id.uuidString)] }
    private var isLocked: Bool { draft.approvedPC != nil }
    private var wrongPC: Bool { isLocked && draft.approvedPC != api?.queueTargetID }
    private var editing: Bool { !isLocked && !busy && !analyzing && !preparingPhoto && !confirming && !finished }
    private var currentReview: InstagramReview? {
        guard let api, let account, account.connected, let accountID = account.accountID, let username = account.username else { return nil }
        return InstagramReview(owner: bot.id, turn: id, pc: api.queueTargetID, account: accountID,
                               username: username, draft: draft, photo: jpeg,
                               reportTarget: draft.timing?.notifyEmail == true ? reportTarget : nil)
    }

    @discardableResult private func save(_ value: AgentInstagramDraft) -> Bool {
        guard !finished else { return false }
        guard store(value) else {
            notice = "Kunne ikke bekræfte den gemte kladde. Åbn samtalen igen, før du fortsætter."
            return false
        }
        return true
    }

    private var ready: Bool {
        guard let state, ["draft", "preparing", "ready"].contains(state), !wrongPC,
              !busy, !preparingPhoto, !analyzing, !finished, proposal == nil, currentReview?.valid == true,
              draft.timing?.isValid != false else { return false }
        return draft.hasPhoto ? preview != nil : AgentInstagramIntent.mediaURL(draft.imageURL) != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let job = draft.scheduledJob {
                Text(job.summary).textSelection(.enabled)
                if job.state == "needs_review" {
                    Button("Behold kladde og fjern stoppet plan", systemImage: "square.and.pencil") { releasing = true }
                        .disabled(busy || wrongPC || api == nil)
                        .confirmationDialog("Fjern den stoppede plan fra PC’en?", isPresented: $releasing, titleVisibility: .visible) {
                            Button("Fjern plan og behold kladde", role: .destructive) { cancelSchedule() }
                            Button("Tilbage", role: .cancel) {}
                        } message: {
                            Text("Kladden og fotokopien på iPhone bevares. Du kan så slette kladden eller selv vælge en fotokopi, et tidspunkt og godkende igen. Intet udgives nu.")
                        }
                }
                if job.state == "scheduled" {
                    Button("Annuller udgivelse", role: .destructive) { cancelling = true }.disabled(busy || wrongPC || api == nil)
                        .confirmationDialog("Annuller det planlagte opslag?", isPresented: $cancelling, titleVisibility: .visible) {
                            Button("Annuller udgivelse", role: .destructive) { cancelSchedule() }
                            Button("Behold opslaget", role: .cancel) {}
                        }
                }
            } else {
                editor
            }
            if let notice { Text(notice).font(.callout) }
            if busy || preparingPhoto { ProgressView() }
            if api != nil {
                Button("Opdatér status", systemImage: "arrow.clockwise") { refresh += 1 }.disabled(busy)
            }
            if !isLocked, draft.scheduledJob == nil {
                Button("Slet kladde", systemImage: "trash", role: .destructive) { deletion = true }
                    .disabled(!editing)
                    .confirmationDialog("Slet Instagram-kladden?", isPresented: $deletion, titleVisibility: .visible) {
                        Button("Slet kladde og fotokopi", role: .destructive) {
                            if store(nil) { finished = true; jpeg = nil; original = nil }
                        }
                        Button("Behold", role: .cancel) {}
                    } message: {
                        Text("Fjerner kun dette opgavekort, tekst og lokal fotokopi hos \(bot.name). Dine originaler og Instagram ændres ikke.")
                    }
            }
            if draft.scheduledJob != nil || (!isLocked && (draft.hasPhoto || !draft.contents.isEmpty)) {
                Button("Nyt Instagram-opslag", systemImage: "plus") {
                    if save(draft) { newDraft() }
                }.disabled(busy || preparingPhoto || analyzing || confirming)
            }
        }
        .privacySensitive()
        .task(id: refresh) { await reload() }
        .task(id: picker) { if let picker { await loadPhoto(picker) } }
        // Keep image decoding off the composer keystroke path.
        .onChange(of: jpeg, initial: true) { _, data in preview = data.flatMap { UIImage(data: $0) } }
        .onChange(of: requestedPlan, initial: true) { _, request in
            guard let request, request.turn == id, !isLocked else { return }
            draft.timing = request.timing
            save(draft)
            planApplied()
        }
        .onChange(of: phase) { _, value in if value == .active, !busy { refresh += 1 } }
        .task(id: draft) {
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            save(draft)
        }
        .onDisappear {
            processing?.cancel()
            review = nil
            if !finished { save(draft) }
        }
    }

    @ViewBuilder private var editor: some View {
            if let name = account?.username, account?.connected == true {
                Label("@\(name)", systemImage: "person.crop.circle")
                if !draft.matches(username: name) {
                    FadedDetailText("Kontoen matcher ikke @\(draft.requestedUsername ?? targetName). Forbind den rigtige konto, før du fortsætter.")
                }
            } else if account?.connected == true {
                FadedDetailText("Instagram har ikke oplyst kontonavnet. Tjek forbindelsen, og opdatér status.")
            } else if api == nil {
                FadedDetailText("Redigér foto og tekst på iPhone. Konto, planlægning og udgivelse bruger den forbundne PC med Composio.")
            }
            if needsConnection { connectionChoices }
            draftFields.disabled(!editing)
            if analyzing {
                HStack {
                    ProgressView("Arbejder på kladden")
                    Spacer()
                    Button("Stop") { processing?.cancel() }
                }
            }
            InstagramTimingFields(timing: $draft.timing).disabled(!editing)
                .onChange(of: draft.timing?.notifyEmail) { reportTarget = nil }
            if draft.timing != nil, !draft.hasPhoto {
                FadedDetailText("Et link kan skifte billede. Vælg et foto fra Fotos og godkend den viste kopi, hvis opslaget skal udgives senere. Din original ændres ikke.")
            }
            if draft.timing?.notifyEmail == true, !isLocked {
                if let reportTarget { Text(verbatim: "Rapport til " + reportTarget.recipient) }
                Button("Kontrollér mailadresse på PC", systemImage: "envelope.badge") { checkReportTarget() }
                    .disabled(!editing || api == nil)
                FadedDetailText("Vælg opfølgning i chatten alene, hvis du ikke ønsker at dele rapporten med Gmail.")
            }
            if !draft.contents.isEmpty {
                DisclosureGroup("Se hele opslagsteksten") { Text(draft.contents).textSelection(.enabled) }
            }
            Button("Gennemgå opslag", systemImage: "checklist") {
                guard ready, save(draft) else { return }
                review = currentReview
                confirming = true
            }
                .disabled(!ready)
                .sheet(isPresented: $confirming, onDismiss: { review = nil }) {
                    if let review { reviewSheet(review) }
                }
    }

    private var needsConnection: Bool {
        guard api != nil, !isLocked else { return false }
        guard let account else { return notice != nil }
        guard account.connected, let name = account.username else { return true }
        return !draft.matches(username: name)
    }

    private var connectionChoices: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Forbind Instagram til \(bot.name)").font(.headline)
            Button("Log ind på iPhone", systemImage: "iphone") { connect() }
            Button("Log ind på Windows-PC", systemImage: "desktopcomputer") { connectWindows() }
            FadedDetailText("Brug en professionel Instagram-konto. Vælg Windows for et nyt privat vindue på den tilsluttede PC. Din adgangskode skal kun indtastes hos tjenesten. Hvert opslag kræver dit ja.")
        }.disabled(!editing || wrongPC)
    }

    private func reviewSheet(_ item: InstagramReview) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label("\(bot.name) · @\(item.username)", systemImage: "person.crop.circle")
                        .font(.headline)
                    if let photo = item.photo, let image = UIImage(data: photo) {
                        Image(uiImage: image).resizable().scaledToFit()
                            .accessibilityLabel("Kopien som bliver udgivet")
                    } else {
                        Text(item.draft.imageURL).textSelection(.enabled)
                        FadedDetailText("Instagram henter det foto, som linket viser ved udgivelsen. Vælg et foto fra iPhone i stedet, hvis billedet skal være låst.")
                    }
                    Text(verbatim: item.draft.contents).textSelection(.enabled)
                    Divider()
                    if let timing = item.draft.timing {
                        Label(timing.publish.formatted(date: .abbreviated, time: .shortened), systemImage: "clock")
                        if let follow = timing.followUp {
                            Text("Opfølgning " + follow.formatted(date: .abbreviated, time: .shortened) +
                                 " i chatten.")
                            if let target = item.reportTarget {
                                Text(verbatim: "Opslagstekst og målinger sendes også til " + target.recipient + " via Gmail.")
                            }
                        }
                        FadedDetailText("PC’en gemmer denne fotokopi, teksten og tidspunktet. Er den slukket, kan opslaget først udgives, når tjenesten kører igen.")
                    }
                    FadedDetailText("Dit ja gælder kun dette opslag på @\(item.username). Foto og tekst sendes via PC’en og Composio til Instagram.")
                    if !ready || item != currentReview {
                        Text("Indhold, konto eller tidspunkt er ændret. Gå tilbage og gennemgå kladden igen.")
                    }
                    Button(item.draft.timing == nil ? "Godkend og udgiv nu" : "Godkend tidspunkt og opslag") {
                        submit()
                        confirming = false
                    }.buttonStyle(.borderedProminent).disabled(!ready || item != currentReview)
                }.frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .musePageSurface()
            .navigationTitle("Gennemgå opslag")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Tilbage") { confirming = false } } }
        }
        .privacySensitive()
    }

    @ViewBuilder private var draftFields: some View {
        if let preview {
            Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 240)
                .accessibilityLabel("Beskæring som bliver udgivet på Instagram")
            photoTools
        }
        if draft.hasPhoto {
            Button("Fjern fotokopi", systemImage: "trash", role: .destructive) { removingPhoto = true }
                .confirmationDialog("Fjern fotokopien fra kladden?", isPresented: $removingPhoto, titleVisibility: .visible) {
                    Button("Fjern kopien", role: .destructive) {
                        guard editing else { return }
                        var cleared = draft
                        cleared.edit = nil
                        cleared.hasPhoto = false
                        cleared.photoRevision = nil
                        if save(cleared) {
                            self.jpeg = nil; original = nil; picker = nil; draft = cleared; proposal = nil
                        }
                    }
                    Button("Behold", role: .cancel) {}
                } message: {
                    Text("Teksten bevares. Originalen i Fotos ændres ikke.")
                }
        }
        PhotosPicker(selection: $picker, matching: .images) {
            Label(jpeg == nil ? "Vælg foto fra iPhone" : "Skift foto", systemImage: "photo")
        }
        if !draft.hasPhoto {
            DisclosureGroup("Brug et billedlink", isExpanded: $showingLink) {
                TextField("Offentligt HTTPS-link til et JPEG-foto", text: $draft.imageURL)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
        composition
    }

    private var photoTools: some View {
        VStack(alignment: .leading, spacing: 9) {
            let current = draft.edit ?? InstagramPhotoEdit()
            if destination == "iPhone" {
                Button("Klargør med \(bot.name) på iPhone", systemImage: "wand.and.stars") {
                    prepareLocally()
                }
                FadedDetailText("Tilføjer klarhed på et urørt foto, læser teksten og foreslår overskrift, tekst og hashtags. Du godkender selv opslaget.")
            }
            Picker("Beskæring", selection: Binding(get: { current.format }, set: { value in
                var next = current; next.format = value; changeEdit(next)
            })) {
                ForEach(InstagramPhotoEdit.Format.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            Picker("Billedstil", selection: Binding(get: { current.finish }, set: { value in
                var next = current; next.finish = value; changeEdit(next)
            })) {
                ForEach(InstagramPhotoEdit.Finish.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            HStack {
                Button("Drej", systemImage: "rotate.right") {
                    var next = current; next.quarterTurns = (current.quarterTurns + 1) % 4; changeEdit(next)
                }
                Spacer()
                Button("Nulstil foto") { changeEdit(InstagramPhotoEdit()) }
            }
            FadedDetailText("Kun kopien ændres. Hele fotoet bevarer alle kanter. Vælg Portræt eller Kvadrat for at beskære.")
            Button("Læs billedets tekst på iPhone", systemImage: "text.viewfinder") { readPhoto() }
        }
    }

    private func changeEdit(_ edit: InstagramPhotoEdit) {
        guard editing, let original else { return }
        preparingPhoto = true
        processing = Task {
            defer { preparingPhoto = false }
            do {
                let display = try await AgentInstagramPhoto.render(original, edit: edit)
                var edited = draft
                edited.edit = edit
                if save(edited) { draft = edited; jpeg = display; proposal = nil }
            } catch { if !Task.isCancelled { notice = "Fotoet kunne ikke ændres. Det tidligere valg er bevaret." } }
        }
    }

    private var composition: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Emne og synlige detaljer", text: Binding(get: { draft.subject }, set: {
                draft.subject = $0
                proposal = nil
            }), axis: .vertical).lineLimit(1...5)
            FadedDetailText("Ret navne og tal, før du beder \(bot.name) skrive. Kun emnet og dine tilladte præferencer bruges til forslaget.")
            Button("Foreslå titel, tekst og hashtags · \(destination)", systemImage: "wand.and.stars") { generate() }
                .disabled(draft.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.subject.count > 1_200)
            if draft.subject.count > 1_200 { FadedDetailText("Forkort emnet til 1.200 tegn.") }
            if let proposal {
                VStack(alignment: .leading, spacing: 8) {
                    Text(proposal.title).font(.headline)
                    Text(proposal.caption)
                    Text(proposal.hashtags.joined(separator: " ")).foregroundStyle(.secondary)
                    HStack {
                        Button("Brug forslaget") {
                            draft.headline = proposal.title
                            draft.caption = proposal.caption
                            draft.hashtags = proposal.hashtags.joined(separator: " ")
                            self.proposal = nil
                            save(draft)
                        }
                        Spacer()
                        Button("Kassér") { self.proposal = nil }
                    }
                }.padding().background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
            }
            TextField("Titel", text: Binding(get: { draft.headline ?? "" }, set: { draft.headline = $0 }))
            TextField("Billedtekst", text: $draft.caption, axis: .vertical).lineLimit(2...8)
            TextField("Hashtags", text: Binding(get: { draft.hashtags ?? "" }, set: { draft.hashtags = $0 }), axis: .vertical)
                .autocorrectionDisabled().textInputAutocapitalization(.never).lineLimit(1...4)
            if !InstagramCopy.valid(draft.tags) { FadedDetailText("Brug højst fem hashtags med bogstaver, tal eller understregning.") }
            if draft.contents.unicodeScalars.count > 2200 { FadedDetailText("Forkort opslaget til samlet 2.200 tegn.") }
        }
    }

    private func readPhoto() {
        guard editing, let jpeg else { return }
        analyzing = true
        processing = Task {
            defer { analyzing = false }
            do {
                let text = try await AgentChatPhotoReply.instagramText(jpeg)
                try Task.checkCancellation()
                guard !text.isEmpty else { notice = "Jeg kan ikke læse en tydelig tekst. Skriv motivet med egne ord."; return }
                let subject = draft.subject.trimmingCharacters(in: .whitespacesAndNewlines)
                if !subject.contains(text) { draft.subject = subject.isEmpty ? text : subject + "\n" + text }
                proposal = nil
                notice = "Læs de fundne detaljer igennem. Der er intet sendt eller udgivet."
                save(draft)
            } catch { if !Task.isCancelled { notice = "Fotoet kunne ikke aflæses. Beskriv motivet i emnefeltet." } }
        }
    }

    private func prepareLocally() {
        guard editing, destination == "iPhone", let original, let jpeg else { return }
        analyzing = true
        notice = nil
        proposal = nil
        processing = Task {
            defer { analyzing = false }
            do {
                var edited = draft
                var display = jpeg
                if edited.edit == InstagramPhotoEdit() {
                    let edit = InstagramPhotoEdit(finish: .crisp)
                    display = try await AgentInstagramPhoto.render(original, edit: edit)
                    edited.edit = edit
                }
                let text = (try? await AgentChatPhotoReply.instagramText(display)) ?? ""
                try Task.checkCancellation()
                let subject = draft.subject.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty, !subject.contains(text), !AssistantPreferenceSemantics.sensitive(text) {
                    edited.subject = subject.isEmpty ? text : subject + "\n" + text
                }
                guard save(edited) else { return }
                draft = edited
                self.jpeg = display
                try await requestCopy(phoneOnly: true)
            } catch { if !Task.isCancelled { notice = AppErrorPresentation(error).title } }
        }
    }

    private func generate() {
        guard editing else { return }
        analyzing = true
        notice = nil
        proposal = nil
        processing = Task {
            defer { analyzing = false }
            do { try await requestCopy(phoneOnly: false) }
            catch { if !Task.isCancelled { notice = AppErrorPresentation(error).title } }
        }
    }

    private func requestCopy(phoneOnly: Bool) async throws {
        let subject = draft.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subject.isEmpty, subject.count <= 1_200 else {
            notice = subject.isEmpty ? "Jeg kunne ikke læse motivet. Skriv kort, hvad du vil vise." : "Forkort emnet til 1.200 tegn."
            return
        }
        guard !AssistantPreferenceSemantics.sensitive(subject) else {
            notice = "Fjern private koder og oplysninger fra emnet, før du beder om et forslag."
            return
        }
        let answer = try await suggest(subject, phoneOnly)
        try Task.checkCancellation()
        guard let copy = InstagramCopy.parse(answer, evidence: subject) else {
            notice = "Forslaget manglede tekst eller indeholdt uventede oplysninger. Den nuværende kladde er bevaret."
            return
        }
        proposal = copy
    }

    private func loadPhoto(_ item: PhotosPickerItem) async {
        guard editing else { return }
        preparingPhoto = true
        defer { if picker == item { preparingPhoto = false; picker = nil } }
        do {
            guard let image = try await item.loadTransferable(type: AgentInstagramPhoto.self) else { throw APIError.malformed }
            let edit = InstagramPhotoEdit()
            let display = try await AgentInstagramPhoto.render(image.jpeg, edit: edit)
            guard !isLocked, !finished, picker == item, save(draft) else { return }
            try Task.checkCancellation()
            let data = MigratedAppData.shared
            let previous = try data.instagramPhoto(id)
            try data.saveInstagramPhoto(image.jpeg, id: id)
            var changed = draft
            changed.imageURL = ""
            changed.hasPhoto = true
            changed.edit = edit
            changed.photoRevision = UUID()
            guard save(changed) else {
                if let previous { try data.saveInstagramPhoto(previous, id: id) }
                else { try data.removeInstagramPhoto(id) }
                return
            }
            jpeg = display
            original = image.jpeg
            draft = changed
            proposal = nil
            notice = "Kontrollér at tekst og motiv passer sammen inden godkendelse."
        } catch {
            if !Task.isCancelled { notice = "Kunne ikke klargøre fotoet. Vælg et andet billede." }
        }
    }

    private func reload() async {
        if draft.hasPhoto && jpeg == nil && !preparingPhoto {
            preparingPhoto = true
            if let data = try? MigratedAppData.shared.instagramPhoto(id) {
                original = data
                // Older saved drafts are already rendered. Show their exact pixels.
                if let edit = draft.edit { jpeg = try? await AgentInstagramPhoto.render(data, edit: edit) }
                else { jpeg = data }
            }
            preparingPhoto = false
            if jpeg == nil { notice = "Fotoet mangler på telefonen. Vælg det igen." }
        }
        guard let api, !Task.isCancelled, !busy, !finished else { return }
        if wrongPC { notice = "Forbind den PC, som godkendelsen blev sendt til."; return }
        state = nil
        do {
            if isLocked, draft.timing != nil {
                let job: AgentInstagramJob = try await api.moduleJSON("composio/instagram/schedule/\(id.uuidString)",
                                                                       timeout: 20, query: agentQuery)
                try Task.checkCancellation()
                if acceptJob(job) {
                    if job.state == "check_receipt" {
                        let receipt: Receipt = try await api.moduleJSON("composio/instagram/receipts/\(id.uuidString)",
                                                                       timeout: 15, query: agentQuery)
                        try Task.checkCancellation()
                        _ = accept(receipt)
                    }
                    return
                }
            }
            let receipt: Receipt = try await api.moduleJSON("composio/instagram/receipts/\(id.uuidString)", timeout: 15,
                                                           query: agentQuery)
            try Task.checkCancellation()
            if accept(receipt) { return }
            let profile: Account = try await api.moduleJSON("composio/instagram/status", timeout: 25, query: agentQuery)
            try Task.checkCancellation()
            account = profile
            state = receipt.state
            if receipt.state == "publishing" { notice = "Afventer bekræftelse fra Instagram. Tjek kontoen eller opdatér status." }
            else if isLocked, receipt.state == "draft" {
                draft.approvedPC = nil; draft.approvedAccount = nil; draft.approvedUsername = nil
                draft.scheduledJob = nil
                notice = "PC’en har ingen registreret udgivelse. Du kan gennemgå kladden igen."
            } else if let pinned = draft.approvedAccount, pinned != profile.accountID {
                notice = "Forbind den konto, du godkendte opslaget til."
            } else if state == "preparing" || state == "ready" {
                notice = "Instagram har modtaget billedet. Du kan fortsætte med samme opslag."
            } else if state == "draft" && (!draft.hasPhoto || jpeg != nil) { notice = nil }
        } catch {
            if !Task.isCancelled { account = nil; state = nil; notice = explanation(error) }
        }
    }

    private func checkReportTarget() {
        guard editing, let api, draft.timing?.notifyEmail == true else { return }
        busy = true
        notice = nil
        reportTarget = nil
        Task {
            defer { busy = false }
            do {
                let target: InstagramReportTarget = try await api.moduleJSON("composio/instagram/report-target",
                                                                             timeout: 20, query: agentQuery)
                if !finished, draft.timing?.notifyEmail == true { reportTarget = target }
            } catch {
                notice = explanation(error) + " Du kan stadig få rapporten i chatten uden mail."
            }
        }
    }

    private func submit() {
        guard let approved = review, currentReview == approved, ready, let api else {
            notice = "Kontoen eller indholdet blev ændret. Gennemgå opslaget igen."
            return
        }
        review = nil
        let content = approved.draft
        let body = Submission(id: approved.turn, accountID: approved.account, caption: content.contents,
                              imageURL: content.hasPhoto ? nil : AgentInstagramIntent.mediaURL(content.imageURL)?.absoluteString,
                              image_jpeg: approved.photo,
                              publishAt: content.timing?.publish.timeIntervalSince1970,
                              followUpAt: content.timing?.followUp?.timeIntervalSince1970,
                              notifyEmail: content.timing?.notifyEmail, mailBinding: approved.reportTarget?.binding)
        busy = true; notice = nil
        Task {
            defer { busy = false }
            do {
                let live: Account = try await api.moduleJSON("composio/instagram/status", timeout: 25, query: agentQuery)
                try Task.checkCancellation()
                guard live.connected, live.accountID == approved.account, live.username == approved.username,
                      currentReview == approved, content.timing?.isValid != false, !finished else {
                    account = live
                    notice = "Forbindelsen, kontoen, tidspunktet eller opslaget er ændret. Intet er sendt. Gennemgå det igen."
                    return
                }
                var locked = content
                locked.approvedPC = approved.pc
                locked.approvedAccount = approved.account
                locked.approvedUsername = approved.username
                // Durably reserve this turn before the first write. The PC also
                // checks profile, immutable content digest and bot-scoped ID.
                guard save(locked) else { return }
                draft = locked
                if body.publishAt != nil {
                    let job: AgentInstagramJob = try await api.moduleJSON("composio/instagram/schedule",
                                                                           upload: JSONEncoder().encode(body), timeout: 90, query: agentQuery)
                    guard acceptJob(job) else { throw APIError.malformed }
                    return
                }
                let receipt: Receipt = try await api.moduleJSON("composio/instagram/publish", upload: JSONEncoder().encode(body),
                                                                timeout: 110, query: agentQuery)
                guard accept(receipt) else { throw APIError.malformed }
            } catch {
                state = nil
                notice = explanation(error) + " Tryk på Opdatér status."
            }
        }
    }

    private func acceptJob(_ job: AgentInstagramJob) -> Bool {
        guard job.id == id, job.state != "draft" else { return false }
        notice = nil
        if job.completed { finished = true; published(job.summary) }
        else {
            draft.scheduledJob = job
            save(draft)
        }
        return true
    }

    private func cancelSchedule() {
        guard let api, !busy, !wrongPC, let plan = draft.scheduledJob,
              ["scheduled", "needs_review"].contains(plan.state) else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let job: AgentInstagramJob = try await api.moduleJSON("composio/instagram/schedule/\(id.uuidString)/cancel",
                                                                       upload: Data("{}".utf8), query: agentQuery)
                if job.id == id, job.state == "draft", plan.state == "needs_review" {
                    var editable = draft
                    editable.scheduledJob = nil
                    editable.approvedPC = nil
                    editable.approvedAccount = nil
                    editable.approvedUsername = nil
                    guard save(editable) else { return }
                    draft = editable
                    reportTarget = nil
                    notice = "Kladden er bevaret. Gennemgå foto, konto og tidspunkt, før du godkender igen."
                    busy = false
                    refresh += 1
                    return
                }
                guard acceptJob(job) else { throw APIError.malformed }
            } catch { notice = explanation(error) }
        }
    }

    private func accept(_ receipt: Receipt) -> Bool {
        guard receipt.confirmed else { return false }
        finished = true
        let account = targetName.isEmpty ? "Instagram" : "@\(targetName)"
        published("Opslaget er udgivet på \(account).")
        return true
    }

    private func connectWindows() {
        guard let api, editing, !wrongPC else { return }
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do {
                let result: WindowsLogin = try await api.moduleJSON("composio/instagram/login/windows",
                    upload: JSONEncoder().encode(["open": true]), timeout: 65, query: agentQuery)
                guard result.requested, result.botID == bot.id,
                      ["Microsoft Edge", "Brave", "Google Chrome"].contains(result.browser) else { throw APIError.malformed }
                notice = "Se efter et privat vindue i \(result.browser) på PC’en. Log ind, luk vinduet, og tryk Opdatér status her for at kontrollere kontoen."
            } catch {
                notice = explanation(error) + " Du kan også vælge Log ind på iPhone."
            }
        }
    }

    private func connect() {
        guard let api, !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let link: ComposioLink = try await api.moduleJSON("composio/instagram/link", upload: Data("{}".utf8),
                                                                 timeout: 65, query: agentQuery)
                guard let host = link.url.host?.lowercased(), link.url.scheme == "https",
                      link.url.user == nil, link.url.password == nil,
                      ["composio.dev", "composio.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) else {
                    throw APIError.malformed
                }
                openURL(link.url)
            } catch { notice = explanation(error) }
        }
    }

    private func explanation(_ error: Error) -> String {
        if case APIError.http(let status, let problem) = error {
            if status == 404 { return "Opdatér FadedAI på PC’en for at bruge Instagram." }
            if let detail = problem?.message { return detail }
        }
        return AppErrorPresentation(error).title
    }
}
