import SwiftUI
import PhotosUI
import VisionKit
import ImageIO

private struct StudioQR: Decodable {
    let version: Int
    let address: String
    let token: String
    let expiresAt: Date
    let nonce: String?

    @MainActor static var used = Set<String>()
    @MainActor static func read(_ raw: String) throws -> Self {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard raw.utf8.count <= 2048, let qr = try? decoder.decode(Self.self, from:Data(raw.utf8)),
              qr.version == 1, LabComputerInvite.local(qr.address), qr.expiresAt > Date(),
              (1...512).contains(qr.token.utf8.count),
              qr.token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw LabComputerError("Åbn en ny FadedAI-parringskode på PC’en.")
        }
        if let nonce = qr.nonce, !used.insert(nonce).inserted { throw LabComputerError("Åbn en ny QR-kode.") }
        return qr
    }
}

struct LabImageFigure {
    let variant: String
    let motion: Double
    let making: LabHumanMood
    let finished: LabHumanMood

    init?(_ bot: LabBot) {
        guard bot.mascotID != "classic" else { return nil }
        variant = bot.mascotID
        motion = bot.motionLevel
        making = bot.reaction(.typing)
        finished = bot.reaction(.finished)
    }
}

@MainActor struct LabPrivateImages: View {
    var startWithShore = false
    var figure: LabImageFigure? = nil
    var initialPrompt = ""
    var saveResult: (@MainActor (String, Data) async throws -> Void)? = nil
    @State private var rendering = false
    @State private var completed: UUID?
    @State private var seeded = false
    @State private var pc: StudioQR?
    @State private var scan = false
    @State private var prompt = ""
    @State private var phone = true
    @State private var model = LabImageModel.flux
    @State private var revision = 0
    @State private var adult = false
    @State private var picks: [PhotosPickerItem] = []
    @State private var refs: [Data] = []
    @State private var output: UIImage?
    @State private var previousOutput: UIImage?
    @State private var showPrevious = false
    @State private var notice = ""
    @State private var job: Task<Void,Never>?
    @State private var loading = false
    @State private var selection = UUID()
    @State private var session = UUID()

    var body: some View {
        Section("Privat billedstudie") {
            if let output {
                if previousOutput != nil {
                    Picker("Sammenlign variationer", selection: $showPrevious) {
                        Text("Forrige").tag(true)
                        Text("Seneste").tag(false)
                    }.pickerStyle(.segmented)
                }
                let selected = showPrevious ? previousOutput ?? output : output
                Image(uiImage:selected).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:16))
                ShareLink(item: Image(uiImage: selected), preview: SharePreview("Billedvariation", image: Image(uiImage: selected))) {
                    Label("Del denne variation", systemImage: "square.and.arrow.up")
                }
                Button("Brug resultatet som reference") {
                    do {
                        guard let data = selected.pngData() else { throw DirectError.invalid }
                        refs = [try Self.thumbnail(data)]
                    } catch { notice = error.localizedDescription }
                }.disabled(job != nil || loading)
                Button("Fjern vist variation", role: .destructive) {
                    completed = nil
                    if !showPrevious { self.output = previousOutput }
                    previousOutput = nil
                    showPrevious = false
                }.disabled(job != nil)
            }
            Picker("Kør på",selection:$phone) {
                Text("iPhone").tag(true)
                Text("PC").tag(false)
            }.pickerStyle(.segmented).disabled(job != nil)
            if phone {
                Picker("Billedmodel",selection:$model) {
                    ForEach(LabImageModel.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }.disabled(job != nil)
                if !model.installed {
                    Button(model == .flux ? "Hent FLUX · 8,7 GB" : "Hent SD 1.5 · 2,1 GB") { download() }
                        .disabled(job != nil).id(revision)
                }
            }
            if !phone && pc == nil {
                Button("Forbind billed-PC med QR",systemImage:"qrcode.viewfinder") { scan = true }
                    .disabled(!DataScannerViewController.isSupported || !DataScannerViewController.isAvailable)
            }
            if saveResult != nil {
                Text("Det færdige billede gemmes automatisk i denne samtale.").font(.footnote)
            }
            TextField("Beskriv billedet eller en ændring", text:$prompt, axis:.vertical)
                .disabled(job != nil)
            if !phone { Picker("Billedmotor",selection:$adult) {
                Text("FLUX").tag(false)
                Text("FLUX · voksenprofil").tag(true)
            } }
            PhotosPicker(selection:$picks,maxSelectionCount:2,selectionBehavior:.ordered,matching:.images) {
                Label("Vælg op til to referencer",systemImage:"photo.on.rectangle")
            }.disabled(job != nil)
            if !refs.isEmpty {
                HStack {
                    ForEach(refs.indices,id:\.self) { i in
                        if let image = UIImage(data:refs[i]) {
                            Image(uiImage:image).resizable().scaledToFit().frame(height:58)
                                .accessibilityLabel("Reference " + String(i+1))
                        }
                    }
                    Spacer()
                    Button("Fjern") { picks = []; refs = [] }.disabled(job != nil)
                }
            }
            if let figure, rendering || completed != nil {
                HStack(spacing: 16) {
                    YoungYNView(mood: rendering ? figure.making : figure.finished, portrait: false,
                                motion: figure.motion, variant: figure.variant)
                        .frame(width: 86, height: 86)
                    Text(rendering ? (phone ? "Skaber på iPhone" : "Venter på din PC") : "Billedet er klar")
                        .font(.headline)
                }
                .task(id: completed) {
                    guard let id = completed else { return }
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    if id == completed { completed = nil }
                }
            }
            if job == nil {
                Button(phone ? "Generér på iPhone" : "Generér på min PC", systemImage:"sparkles") { render() }
                    .disabled((phone ? !model.installed || (model == .sd && refs.count > 1) : pc == nil) || loading || prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || prompt.count > 1000)
            } else {
                HStack {
                    ProgressView()
                    if !rendering { Text("Henter model") }
                    else if figure == nil { Text(phone ? "Arbejder på iPhone" : "Afventer billed-PC") }
                    Spacer()
                    Button("Stop ventetid") { job?.cancel() }
                }
            }
            Text(notice.isEmpty ? (phone ? "Billeder og referencer behandles på denne iPhone." : "Kun beskrivelsen og de viste referencer sendes til din PC.") : notice).font(.footnote)
        }
        .onAppear {
            guard !seeded else { return }
            if !initialPrompt.isEmpty {
                seeded = true
                prompt = initialPrompt
                if !model.installed && LabImageModel.sd.installed { model = .sd }
                return
            }
            guard startWithShore else { return }
            seeded = true
            do {
                guard let image = UIImage(named: "HomeShore"), let data = image.jpegData(compressionQuality: 0.9)
                else { throw DirectError.invalid }
                refs = [try Self.thumbnail(data)]
                prompt = "Bevar kysten, og giv aftensolen en blød, gylden glød."
            } catch { notice = "Kystbilledet kunne ikke åbnes. Vælg en anden reference." }
        }
        .sheet(isPresented:$scan) {
            LabPCScanner { result in
                scan = false
                do { pc = try StudioQR.read(result.get()); notice = "" }
                catch { notice = error.localizedDescription }
            }
        }
        .task(id:picks) {
            let stamp = UUID()
            selection = stamp
            loading = !picks.isEmpty
            defer { if stamp == selection { loading = false } }
            guard !picks.isEmpty else { return }
            refs = []
            do {
                var ready: [Data] = []
                for item in picks {
                    guard let data = try await item.loadTransferable(type:Data.self) else { throw DirectError.invalid }
                    ready.append(try Self.thumbnail(data))
                }
                try Task.checkCancellation()
                if stamp == selection { refs = ready }
            } catch { if !Task.isCancelled { notice = "Billedet kunne ikke læses." } }
        }
        .onDisappear {
            rendering = false; completed = nil
            session = UUID(); selection = UUID(); job?.cancel(); job = nil
            pc = nil; refs = []; output = nil; previousOutput = nil; showPrevious = false; prompt = ""; picks = []
        }
    }

    private static func thumbnail(_ data:Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData,nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source,0,[
                kCGImageSourceCreateThumbnailFromImageAlways:true,
                kCGImageSourceCreateThumbnailWithTransform:true,
                kCGImageSourceThumbnailMaxPixelSize:768] as CFDictionary),
              min(image.width,image.height) >= 32,
              let jpeg = UIImage(cgImage:image).jpegData(compressionQuality:0.85),
              jpeg.count <= 1_000_000 else { throw DirectError.invalid }
        return jpeg
    }

    private func download() {
        completed = nil
        let stamp = session
        job = Task {
            defer { if stamp == session { job = nil; revision += 1 } }
            do {
                try await model.install { text in if stamp == session { notice = text } }
                if stamp == session { notice = "Modellen er klar." }
            } catch { if stamp == session { notice = error.localizedDescription } }
        }
    }

    private func accept(_ image: UIImage, description: String) async throws {
        if let saveResult {
            notice = "Gemmer billedet i samtalen…"
            guard let data = image.pngData() else { throw DirectError.invalid }
            try await saveResult(description,data)
            return
        }
        if figure != nil { completed = UUID() }
        previousOutput = output
        output = image
        showPrevious = false
        notice = ""
    }

    private func render() {
        guard job == nil else { return }
        completed = nil
        let description = prompt
        if phone {
            let stamp = session
            rendering = true
            notice = "Genererer lokalt…"
            job = Task {
                defer { if stamp == session { rendering = false; job = nil } }
                do {
                    let image = try await model.render(description,refs:refs)
                    try Task.checkCancellation()
                    if stamp == session { try await accept(image, description:description) }
                } catch { if stamp == session { notice = Task.isCancelled ? "Ventetiden blev stoppet." : error.localizedDescription } }
            }
            return
        }
        guard let pc, job == nil else { return }
        let route = refs.count == 2 ? "private-image-pair" : "private-image"
        guard let url = URL(string:"http://"+pc.address+":8765/api/modules/v1/lumi/ecba4ff7-69b2-5a9c-a028-d93ef6ec7983/"+route) else { return }
        var body = ["prompt":prompt,"engine":adult ? "flux2-adult" : "flux2"]
        if let first = refs.first { body["reference"] = first.base64EncodedString() }
        if refs.count == 2 { body["secondReference"] = refs[1].base64EncodedString(); body["pairMode"] = "references" }
        let stamp = session
        rendering = true
        job = Task {
            defer { if stamp == session { rendering = false; job = nil } }
            do {
                var req = URLRequest(url:url)
                req.httpMethod = "POST"
                req.httpBody = try JSONEncoder().encode(body)
                req.setValue("application/json",forHTTPHeaderField:"Content-Type")
                req.setValue("Bearer "+pc.token,forHTTPHeaderField:"Authorization")
                req.timeoutInterval = 330
                let config = URLSessionConfiguration.ephemeral
                config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
                let net = URLSession(configuration:config,delegate:LabNoRedirects(),delegateQueue:nil)
                defer { net.invalidateAndCancel() }
                let (data,response) = try await net.data(for:req)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    throw LabComputerError("PC’en afviste billedopgaven. Kontrollér parring og den valgte FLUX-profil.")
                }
                guard data.count <= 15_000_000, data.starts(with:[0x89,0x50,0x4e,0x47]), let image = UIImage(data:data) else { throw DirectError.invalid }
                try Task.checkCancellation()
                if stamp == session { try await accept(image, description:description) }
            } catch { if stamp == session { notice = Task.isCancelled ? "Ventetiden blev stoppet." : error.localizedDescription } }
        }
    }
}

enum LabMediaKind: String, CaseIterable, Codable, Sendable {
    case picture = "Billede", video = "Video", song = "Sang"
    static func detect(_ input: String) -> Self? {
        let s = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if s.range(of:#"^(?:(?:kan|vil) du )?(?:tegn|tegne|draw) (?!ikke |mig ikke )"#,options:.regularExpression) != nil { return .picture }
        let prefix = #"^(?:(?:kan|vil|kunne) du\s+)?(?:venligst\s+)?(?:lav[e]?|skab[e]?|generer[e]?|generér|tegn[e]?|komponer[e]?|komponér|create|generate|make|draw)\s+(?:mig\s+)?(?:(?:en|et|den|det|a|an)\s+)?(?:(?:kort|lille|flot|realistisk|ny|nyt|dansk|short|new|animated|animeret)\s+){0,3}"#
        guard let r = s.range(of:prefix,options:.regularExpression) else { return nil }
        let word = s[r.upperBound...].prefix(while: { $0.isLetter })
        switch word {
        case "billede","billeder","foto","illustration","tegning","image","picture","photo": return .picture
        case "video","videoklip","film","clip": return .video
        case "sang","musik","nummer","song","music","rap": return .song
        default: return nil
        }
    }
}

struct LabMediaRequest: Identifiable {
    let id = UUID()
    let owner: UUID
    let thread: UUID
    let kind: LabMediaKind
    let text: String
}

import AVKit
import AVFoundation

@MainActor struct LabChatMedia: View {
    let request: LabMediaRequest
    let saveResult: @MainActor (String, Data) async throws -> Void
    let figure: LabImageFigure?
    @Environment(\.dismiss) private var dismiss
    @State private var prompt = ""
    @State private var lyrics = ""
    @State private var scan = false
    @State private var pc: StudioQR?
    @State private var job: Task<Void,Never>?
    @State private var path: String?
    @State private var notice = ""
    private var video: Bool { request.kind == .video }

    var body: some View {
        NavigationStack {
            List {
                if request.kind == .picture {
                    LabPrivateImages(figure:figure, initialPrompt:request.text, saveResult:saveResult)
                } else {
                    Section("På din PC") {
                        TextField("Beskriv det, du vil lave",text:$prompt,axis:.vertical)
                            .disabled(job != nil || path != nil)
                        if !video {
                            TextField("Sangtekst (valgfri)",text:$lyrics,axis:.vertical)
                                .disabled(job != nil || path != nil)
                        }
                        if let pc {
                            Text("Valgt PC · " + pc.address)
                            if let job {
                                ProgressView()
                                Button("Stop med at vente") { job.cancel() }
                            } else {
                                Button(path == nil ? (video ? "Lav video på PC" : "Lav sang på PC · 30 sek.") : "Tjek resultat igen") {
                                    start(pc)
                                }.disabled(prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ||
                                           prompt.count > (video ? 1000 : 1500) || lyrics.count > 6000)
                            }
                        } else {
                            Button("Scan FadedAI-koden på PC’en",systemImage:"qrcode.viewfinder") { scan = true }
                                .disabled(!DataScannerViewController.isSupported || !DataScannerViewController.isAvailable)
                        }
                        Text("Kun teksten i felterne sendes til PC’en. Opgaven kan fortsætte og gemmes på PC’en, hvis du lukker. Lad vinduet stå åbent. Filen gemmes automatisk i denne samtale, når den er klar.").font(.footnote)
                        if !notice.isEmpty { Text(notice) }
                    }
                }
            }
            .navigationTitle(request.kind.rawValue)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Luk") { dismiss() } } }
            .onAppear { if prompt.isEmpty { prompt = request.text } }
            .sheet(isPresented:$scan) {
                LabPCScanner { result in
                    scan = false
                    do { pc = try StudioQR.read(result.get()); notice = "" }
                    catch { notice = error.localizedDescription }
                }
            }
            .onDisappear {
                job?.cancel()
            }
        }
    }

    private struct Ticket: Decodable { let id: UUID?; let status: String?; let state: String? }
    private struct Audio: Decodable { let audio: Data }
    private func start(_ computer: StudioQR) {
        guard job == nil else { return }
        notice = "Venter på PC’en…"
        job = Task {
            defer { job = nil }
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            let session = URLSession(configuration:config,delegate:LabNoRedirects(),delegateQueue:nil)
            defer { session.invalidateAndCancel() }
            func fetch(_ route:String, method:String = "GET", body:[String:String]? = nil, limit:Int = 100_000) async throws -> Data {
                try Task.checkCancellation()
                guard let url = URL(string:"http://\(computer.address):8765/api/modules/v1/"+route) else { throw DirectError.invalid }
                var req = URLRequest(url:url)
                req.httpMethod = method
                req.timeoutInterval = 90
                req.setValue("Bearer "+computer.token,forHTTPHeaderField:"Authorization")
                if let body {
                    req.httpBody = try JSONEncoder().encode(body)
                    req.setValue("application/json",forHTTPHeaderField:"Content-Type")
                }
                let (data,response) = try await session.data(for:req)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode), data.count <= limit else {
                    throw LabComputerError("PC’en afviste opgaven. Tjek parringen og om studiet er klar.")
                }
                return data
            }
            do {
                let decoder = JSONDecoder()
                if path == nil {
                    if video {
                        let root = "lumi/ecba4ff7-69b2-5a9c-a028-d93ef6ec7983/video"
                        let data = try await fetch(root,method:"POST",body:["prompt":prompt,"engine":"fast"])
                        guard let key = try decoder.decode(Ticket.self,from:data).id else { throw DirectError.invalid }
                        path = root + "/" + key.uuidString.lowercased()
                    } else {
                        let key = "song-studio/jobs/" + request.id.uuidString.lowercased()
                        _ = try await fetch(key,method:"PUT",body:["title":String(prompt.prefix(80)),"prompt":prompt,"lyrics":lyrics,"language":"da"])
                        path = key
                    }
                }
                guard let path else { throw DirectError.invalid }
                for _ in 0..<120 {
                    let ticket = try decoder.decode(Ticket.self,from:try await fetch(path))
                    let state = video ? ticket.status : ticket.state
                    if state == (video ? "ready" : "completed") {
                        let data: Data
                        if video {
                            data = try await fetch(path+"/file",limit:40_000_000)
                            guard data.dropFirst(4).starts(with:"ftyp".utf8) else { throw DirectError.invalid }
                        } else {
                            let raw = try await fetch(path+"/audio",limit:94_000_000)
                            data = try decoder.decode(Audio.self,from:raw).audio
                            guard data.starts(with:"RIFF".utf8),data.dropFirst(8).starts(with:"WAVE".utf8) else { throw DirectError.invalid }
                        }
                        try Task.checkCancellation()
                        notice = "Kontrollerer og gemmer filen…"
                        try await saveResult(prompt,data)
                        return
                    }
                    guard let state, ["working","queued","submitting","rendering"].contains(state) else {
                        notice = "PC’en meldte ikke et færdigt resultat. Tjek opgaven på PC’en."
                        return
                    }
                    try await Task.sleep(for:.seconds(5))
                }
                notice = "PC’en arbejder stadig. Tjek resultatet igen senere."
            } catch {
                notice = Task.isCancelled ? "Ventetiden er stoppet. Tjek PC’en før du starter igen." :
                    (error as? LabComputerError)?.message ?? "Resultatet kunne ikke hentes. Tjek opgaven på PC’en før du starter igen."
            }
        }
    }
}

struct LabSavedMedia: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let owner: UUID
    let thread: UUID
    let created: Date
    let prompt: String
    let kind: LabMediaKind
    var filename: String {
        switch kind {
        case .picture: "Billede.png"
        case .song: "Sang.wav"
        case .video: "Video.mp4"
        }
    }
}

// Store paths relative to the app container, which can move on an AltStore update.
extension LabSavedMedia {
    func validate(in folder:URL) async throws {
        guard kind != .picture else { return } // Images are encoded locally from UIImage.
        let asset = AVURLAsset(url:folder.appendingPathComponent(filename))
        let tracks = try await asset.loadTracks(withMediaType:kind == .video ? .video : .audio)
        let duration = try await asset.load(.duration)
        guard !tracks.isEmpty, duration.seconds.isFinite, duration.seconds > 0,
              try await asset.load(.isPlayable) else {
            throw LabComputerError("Filen kan ikke afspilles. Den blev ikke gemt.")
        }
    }
}

struct LabMediaArchive: Sendable {
    let root: URL
    let owner: UUID
    let thread: UUID
    private var base: URL { root.appendingPathComponent("ChatMedia-v1").appendingPathComponent(owner.uuidString) }
    private var folder: URL { base.appendingPathComponent(thread.uuidString) }
    private func directory(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString) }
    func file(_ item: LabSavedMedia) -> URL? {
        guard owner == item.owner, thread == item.thread else { return nil }
        return directory(item.id).appendingPathComponent(item.filename)
    }
    func list() throws -> [LabSavedMedia] {
        let fm = FileManager.default
        guard fm.fileExists(atPath:folder.path) else { return [] }
        return try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:nil,options:.skipsHiddenFiles)
            .compactMap { url -> LabSavedMedia? in
                guard let id = UUID(uuidString:url.lastPathComponent),
                      let data = try? Data(contentsOf:url.appendingPathComponent("message.json")),
                      let item = try? JSONDecoder().decode(LabSavedMedia.self,from:data),
                      item.id == id, file(item) != nil else { return nil }
                return item
            }.sorted { $0.created < $1.created }
    }
    func stage(_ item: LabSavedMedia, data: Data) throws -> URL {
        guard file(item) != nil, !data.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("chat-" + UUID().uuidString)
        try fm.createDirectory(at:temp,withIntermediateDirectories:false)
        do {
            try data.write(to:temp.appendingPathComponent(item.filename))
            try JSONEncoder().encode(item).write(to:temp.appendingPathComponent("message.json"))
            return temp
        } catch { try? fm.removeItem(at:temp); throw error }
    }
    func commit(_ item: LabSavedMedia, staged: URL) throws {
        guard file(item) != nil else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try FileManager.default.moveItem(at:staged,to:directory(item.id))
    }
    func delete(_ item: LabSavedMedia) throws {
        guard file(item) != nil else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.removeItem(at:directory(item.id))
    }
    func purge(allThreads: Bool) throws {
        let url = allThreads ? base : folder
        if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) }
    }
}

private struct LabMediaExport: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting:[file],asCopy:true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}

struct LabMediaCard: View {
    let item: LabSavedMedia
    let file: URL
    let remove: () -> Void
    @State private var export = false
    @State private var confirm = false
    @State private var preview: UIImage?
    @State private var player: AVPlayer?
    @State private var missing = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Text(item.prompt).labBubble(own:true)
            Text(item.kind.rawValue).font(.caption.bold())
            if missing {
                Text("Filen kan ikke åbnes på denne iPhone.")
            } else if item.kind == .picture {
                if let preview {
                    Image(uiImage:preview).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius:18))
                } else { ProgressView() }
            } else if let player {
                VideoPlayer(player:player).frame(height:item.kind == .song ? 110 : 230)
                    .clipShape(RoundedRectangle(cornerRadius:16))
            } else {
                Button(item.kind == .song ? "Afspil sang" : "Afspil video",systemImage:"play.circle.fill") {
                    let p = AVPlayer(url:file)
                    player = p
                    p.play()
                }.frame(minHeight:44)
            }
            HStack {
                Button("Hent",systemImage:"arrow.down.circle") { export = true }
                    .disabled(missing)
                Spacer()
                Button("Slet",systemImage:"trash",role:.destructive) { confirm = true }
            }.buttonStyle(.bordered)
        }
        .task(id:file) {
            missing = !FileManager.default.fileExists(atPath:file.path)
            guard !missing else { return }
            if item.kind == .video {
                player = AVPlayer(url:file)
                return
            }
            guard item.kind == .picture else { return }
            let url = file
            let bytes = await Task.detached(priority:.utility) { () -> Data? in
                guard let src = CGImageSourceCreateWithURL(url as CFURL,nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(src,0,[
                        kCGImageSourceCreateThumbnailFromImageAlways:true,
                        kCGImageSourceCreateThumbnailWithTransform:true,
                        kCGImageSourceThumbnailMaxPixelSize:1200
                      ] as CFDictionary) else { return nil }
                return UIImage(cgImage:image).pngData()
            }.value
            guard !Task.isCancelled else { return }
            preview = bytes.flatMap { UIImage(data:$0) }
            missing = preview == nil
        }
        .sheet(isPresented:$export) { LabMediaExport(file:file) }
        .confirmationDialog("Slet fra samtalen?",isPresented:$confirm,titleVisibility:.visible) {
            Button("Slet fra samtalen",role:.destructive) { player?.pause(); player = nil; remove() }
        } message: { Text("Filen og beskeden fjernes fra chatten. Kopier i Filer eller på PC’en bevares.") }
        .onChange(of:phase) { _, value in if value != .active { player?.pause() } }
        .onDisappear { player?.pause(); player = nil; preview = nil }
    }
}
