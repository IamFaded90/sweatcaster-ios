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
            TextField("Beskriv billedet eller en ændring", text:$prompt, axis:.vertical)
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
            guard startWithShore, !seeded else { return }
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

    private func accept(_ image: UIImage) {
        if figure != nil { completed = UUID() }
        previousOutput = output
        output = image
        showPrevious = false
        notice = ""
    }

    private func render() {
        guard job == nil else { return }
        completed = nil
        if phone {
            let stamp = session
            rendering = true
            notice = "Genererer lokalt…"
            job = Task {
                defer { if stamp == session { rendering = false; job = nil } }
                do {
                    let image = try await model.render(prompt,refs:refs)
                    try Task.checkCancellation()
                    if stamp == session { accept(image) }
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
                if stamp == session { accept(image) }
            } catch { if stamp == session { notice = Task.isCancelled ? "Ventetiden blev stoppet." : error.localizedDescription } }
        }
    }
}
