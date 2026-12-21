#if canImport(UIKit)
import SwiftUI
import CryptoKit

private struct BrowserControl {
    let session: UUID
    let manual: Bool
    init?(_ reply: [String:Any]) {
        guard reply["browserProtocol"] as? String == "handoff-v1",
              let raw = reply["browserSession"] as? String, let id = UUID(uuidString: raw),
              let mode = reply["controller"] as? String, ["agent", "manual"].contains(mode) else { return nil }
        session = id
        manual = mode == "manual"
    }

    func receipt(_ reply: [String:Any], action: UUID) -> String? {
        guard manual, let state = Self(reply), state.session == session, state.manual,
              reply["actionID"] as? String == action.uuidString,
              let receipt = reply["serverReceipt"] as? [String:Any],
              let raw = receipt["id"] as? String, let id = UUID(uuidString: raw),
              let status = receipt["status"] as? String, ["accepted", "rejected"].contains(status) else { return nil }
        return "PC rapporterer " + (status == "accepted" ? "accepteret" : "afvist") + " · " + id.uuidString
    }
}

private struct BrowserObservation {
    private(set) var token = UUID()
    private(set) var acknowledged: TimeInterval?
    private var before: Data?
    private(set) var current: Data?
    private var observed: TimeInterval?
    private(set) var confirmedFrame: Data?

    mutating func invalidate() { self = Self() }

    mutating func begin() -> UUID {
        let baseline = current
        invalidate()
        before = baseline
        return token
    }

    mutating func accept(_ id: UUID, at time: TimeInterval) {
        guard token == id, acknowledged == nil else { return }
        acknowledged = time
    }

    mutating func frame(_ id: UUID, digest: Data, started: TimeInterval, finished: TimeInterval) {
        guard id == token, finished >= started else { return }
        if confirmedFrame != digest { confirmedFrame = nil }
        current = digest
        observed = nil
        guard let before, let acknowledged, started > acknowledged, before != digest,
              finished - started <= 5 else { return }
        observed = finished
    }

    func ready(at time: TimeInterval) -> Bool {
        guard let acknowledged, let observed else { return false }
        return time >= observed && time - observed <= 5 && time - acknowledged <= 90
    }

    mutating func consume(_ id: UUID, digest: Data, at time: TimeInterval) -> Bool {
        guard id == token, current == digest, ready(at: time) else { return false }
        invalidate()
        confirmedFrame = digest
        return true
    }
}


struct LabComputerScreen: View {
    let owner: UUID
    let pc: LabComputerInvite
    @Environment(\.scenePhase) private var phase
    @State private var image: UIImage?
    @State private var status = ""
    @State private var entry = ""
    @State private var live = false
    @State private var confirmEnter = false
    @State private var lastFrame: Date?
    @State private var receipt = ""
    @State private var steps: [String] = []
    @State private var showSteps = false
    @State private var observation = BrowserObservation()
    @State private var seenReceipts = Set<UUID>()
    @State private var proof = ""
    @State private var control: BrowserControl?
    @State private var sending = false
    @State private var action: Task<Void, Never>?

    @State private var review = BrowserChecklist()
    @State private var restoredKey: String?

    private var checklistKey: String {
        "lab.browserChecklist.v1." + owner.uuidString + "." + pc.id
    }

    var body: some View {
        VStack(spacing: 16) {
            Toggle(pc.existing == nil ? "Vis live · kun denne bot" : "Vis live · samme skrivebord som i FadedAI", isOn: $live)
            if live, let control {
                Button(control.manual ? "Giv tilbage til agent" : "Overtag fra agent") { handoff(control) }
                if control.manual {
                    Menu("Test kvittering på PC") {
                        Button("Send gyldig prøve") { input("testForm", ["sample":"FadedAI Test"]) }
                        Button("Send tom prøve") { input("testForm", ["sample":""]) }
                    }.disabled(sending || image == nil)
                }
                Text("Browser · " + String(control.session.uuidString.prefix(8))).font(.caption)
            }
            if !review.fields.isEmpty {
                Button { showSteps = true } label: {
                    Label(review.title, systemImage: "list.bullet.clipboard")
                }.font(.subheadline)
            }
            if live && phase == .active, let image {
                if let lastFrame {
                    Text("Fjern · seneste billede " + lastFrame.formatted(date: .omitted, time: .standard))
                        .font(.caption.monospacedDigit())
                }
                Image(uiImage: image)
                    .resizable().scaledToFit()
                    .overlay {
                        GeometryReader { proxy in
                            Color.clear.contentShape(Rectangle()).onTapGesture { location in
                                guard live, proxy.size.width > 0, proxy.size.height > 0 else { return }
                                let x = Int(location.x * image.size.width / proxy.size.width)
                                let y = Int(location.y * image.size.height / proxy.size.height)
                                input("click", ["x":x, "y":y])
                            }
                        }
                    }
                    .accessibilityLabel("Skrivebord i Docker")
            } else if live { ProgressView() }
            if !status.isEmpty { Text(status).font(.footnote) }
            if !receipt.isEmpty { Text(receipt).font(.caption) }
            Spacer()
            HStack {
                SecureField("Tekst til skrivebordet", text: $entry).textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Indsæt") { input("text", ["text":entry]) }.disabled(entry.isEmpty)
            }
            HStack {
                Button("Enter") { confirmEnter = true }
                Button("Tab") { input("key", ["text":"tab"]) }
                Button("Esc") { input("key", ["text":"escape"]) }
                Spacer()
                Button("Op") { scroll(3) }
                Button("Ned") { scroll(-3) }
            }
        }
        .padding()
        .toolbar {
            Button("Trin (\(steps.count))") { showSteps = true }
        }
        .onChange(of: review.fields) { _, _ in observation.invalidate(); receipt = "" }
        .onChange(of: review.position) { _, _ in observation.invalidate(); receipt = "" }
        .task(id: checklistKey) {
            observation.invalidate()
            steps = []; receipt = ""; image = nil
            action?.cancel()
            guard restoredKey != checklistKey else { return }
            review.restore(checklistKey)
            restoredKey = checklistKey
        }
        .sheet(isPresented: $showSteps) {
            NavigationStack {
                List {
                    BrowserChecklistEditor(review: $review, storageKey: checklistKey)
                    Section("Seneste 40 trin · kun denne session") {
                        if steps.isEmpty { Text("Ingen input bekræftet af PC’en.") }
                        ForEach(steps.indices, id: \.self) { i in Text(steps[i]) }
                    }
                    if let current = control, current.manual, observation.acknowledged != nil {
                        Section("Signeret kvittering") {
                            Text("Kun for tjenester med signeret svar og en godkendt offentlig nøgle på PC’en. Brug referencen til den seneste handling.")
                            Text(current.session.uuidString.lowercased() + "|" + observation.token.uuidString).textSelection(.enabled)
                            SecureField("Indsæt kvittering", text: $proof)
                            Button("Kontrollér på parret PC") { checkReceipt(current, observation.token) }
                                .disabled(sending || proof.isEmpty || proof.utf8.count > 1024)
                            Button("Ryd felt") { proof = "" }
                        }
                    }
                    Section("Bekræftelse") {
                        Text("Listen viser kun, hvad PC’en har modtaget. Tekst, feltnavne og skærmbilleder gemmes ikke her.")
                        if !receipt.isEmpty { Text(receipt) }
                        if phase == .active, live, !sending, observation.ready(at: ProcessInfo.processInfo.systemUptime),
                           let digest = observation.current, let image {
                            let token = observation.token
                            Image(uiImage: image).resizable().scaledToFit().privacySensitive()
                                .accessibilityLabel("Skærm efter handling")
                            Text("Handling " + String(token.uuidString.prefix(8))).font(.caption.monospaced())
                            Text("Kun hvis websiden selv viste en kvittering. Dette er din vurdering, ikke en bekræftelse fra tjenesten.")
                            Button("Jeg har set sidens kvittering") {
                                guard phase == .active, live, !sending,
                                      observation.consume(token, digest: digest, at: ProcessInfo.processInfo.systemUptime) else { return }
                                receipt = "Manuelt bekræftet på skærmen · " + String(token.uuidString.prefix(8)) + " · " + Date().formatted(date: .omitted, time: .standard)
                                steps = Array((steps + [receipt]).suffix(40))

                            }
                        }
                    }
                    Button("Ryd trin og bekræftelser", role: .destructive) {
                        steps = []; receipt = ""; observation.invalidate()
                    }
                }
                .navigationTitle("Skrivebordets trin")
                .toolbar { Button("Luk") { showSteps = false } }
            }
        }
        .disabled(sending)
        .navigationTitle("Skrivebord")
        .confirmationDialog("Send Enter til det aktive felt? Det kan indsende en formular.", isPresented: $confirmEnter) {
            Button("Send Enter") { input("key", ["text":"enter"]) }
            Button("Annullér", role: .cancel) {}
        }
        .onDisappear { action?.cancel(); entry = ""; image = nil; live = false }
        .onChange(of: live) { _, value in
            if !value { proof = ""; control = nil; receipt = ""; action?.cancel(); entry = ""; observation.invalidate(); confirmEnter = false }
        }
        .onChange(of: phase) { _, value in
            if value != .active { live = false; entry = ""; confirmEnter = false; image = nil }
        }
        .task(id: (live && phase == .active) ? checklistKey : "") {
            guard live && phase == .active else { image = nil; return }
            while !Task.isCancelled {
                do {
                    let id = observation.token
                    let started = ProcessInfo.processInfo.systemUptime
                    let result = try await LabComputerPairing.request(pc, owner: owner, action: "screen")
                    guard let text = result["image"] as? String, let data = Data(base64Encoded: text),
                          let frame = UIImage(data: data) else { throw DirectError.invalid }
                    try Task.checkCancellation()
                    guard id == observation.token, live, phase == .active else { continue }
                    let next = BrowserControl(result)
                    if result["browserProtocol"] != nil && next == nil { throw DirectError.invalid }
                    if let control, next?.session != control.session { throw DirectError.changed }
                    if next?.manual != control?.manual {
                        receipt = ""
                        observation.invalidate()
                    }
                    control = next
                    let hadManualConfirmation = observation.confirmedFrame != nil
                    observation.frame(id, digest: Data(SHA256.hash(data: data)), started: started, finished: ProcessInfo.processInfo.systemUptime)
                    if hadManualConfirmation && observation.confirmedFrame == nil { receipt = "" }
                    image = frame
                    lastFrame = Date()

                    status = ""
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    if !Task.isCancelled {
                        status = error.localizedDescription
                        live = false
                    }
                    return
                }
            }
        }

    }

    private func handoff(_ previous: BrowserControl) {
        guard live, phase == .active, !sending else { return }
        sending = true
        observation.invalidate()
        image = nil; entry = ""; receipt = ""; confirmEnter = false
        action = Task {
            defer { sending = false }
            do {
                let result = try await LabComputerPairing.request(pc, owner: owner, action: "browserControl",
                    fields: ["actionID":UUID().uuidString, "browserSession":previous.session.uuidString, "controller":previous.manual ? "agent" : "manual"])
                try Task.checkCancellation()
                guard live, phase == .active, let next = BrowserControl(result),
                      next.session == previous.session, next.manual != previous.manual else { throw DirectError.changed }
                control = next
                observation.invalidate()
                image = nil
                steps = Array((steps + [next.manual ? "Overtaget fra agent" : "Givet tilbage til agent"]).suffix(40))
            } catch {
                if !Task.isCancelled { status = error.localizedDescription; live = false }
            }
        }
    }

    private func checkReceipt(_ current: BrowserControl, _ id: UUID) {
        guard live, !sending, phase == .active, current.manual, observation.acknowledged != nil else { return }
        let envelope = proof
        proof = ""
        sending = true
        action = Task {
            defer { sending = false }
            do {
                let reply = try await LabComputerPairing.request(pc, owner: owner, action: "verifyReceipt",
                    fields: ["browserSession":current.session.uuidString, "actionID":id.uuidString, "envelope":envelope])
                try Task.checkCancellation()
                guard live, phase == .active, observation.token == id, control?.session == current.session,
                      control?.manual == true, let value = current.receipt(reply, action:id),
                      let data = reply["serverReceipt"] as? [String:Any], data["scope"] as? String == "signed",
                      let raw = data["id"] as? String, let rid = UUID(uuidString:raw),
                      seenReceipts.insert(rid).inserted else { throw DirectError.invalid }
                observation.invalidate()
                receipt = "Signatur bekræftet · " + value
                steps = Array((steps + [receipt]).suffix(40))
            } catch {
                if !Task.isCancelled && observation.token == id { receipt = "Ikke bekræftet · " + error.localizedDescription }
            }
        }
    }

    private func scroll(_ amount: Int) {
        guard let image else { return }
        input("scroll", ["x":Int(image.size.width / 2), "y":Int(image.size.height / 2), "dy":amount])
    }

    private func input(_ key: String, _ fields: [String:Any]) {
        guard phase == .active, live, image != nil, !sending else { return }
        receipt = ""
        proof = ""
        let id = observation.begin()
        let current = control
        guard current?.manual != false else { return }
        var fields = fields
        if let current {
            fields["browserSession"] = current.session.uuidString
            fields["actionID"] = id.uuidString
        }
        sending = true
        action = Task {
            defer { sending = false }
            do {
                let reply = try await LabComputerPairing.request(pc, owner: owner, action: key, fields: fields)
                try Task.checkCancellation()
                guard live, phase == .active, observation.token == id else { return }
                if let current {
                    guard let next = BrowserControl(reply), next.session == current.session, next.manual,
                          reply["actionID"] as? String == id.uuidString else { throw DirectError.changed }
                }
                let verb = ["testForm":"Lokal prøve", "text":"Indsæt skjult tekst", "click":"Klik", "scroll":"Rul", "key":"Tast"][key] ?? "Input"
                let stamp = Date().formatted(date: .omitted, time: .standard)
                steps = Array((steps + [stamp + " · " + verb + " · " + String(id.uuidString.prefix(8))]).suffix(40))
                if fields["text"] as? String == "enter", key == "key" {
                    observation.accept(id, at: ProcessInfo.processInfo.systemUptime)
                    receipt = "PC-svar kl. " + Date().formatted(date: .omitted, time: .standard) + " · Enter sendt. Kontrollér sidens egen kvittering."
                }
                if key == "click" {
                    observation.accept(id, at: ProcessInfo.processInfo.systemUptime)
                    receipt = "PC-svar kl. " + stamp + " · Klik modtaget. En eventuel indsendelse skal bekræftes på siden."
                }
                if key == "text" { entry = "" }
                if key == "testForm" || ((key == "click" || (key == "key" && fields["text"] as? String == "enter")) && reply["serverReceipt"] != nil) {
                    let isTest = (reply["serverReceipt"] as? [String:Any])?["scope"] as? String == "local-test"
                    guard isTest == (key == "testForm") else { throw DirectError.invalid }
                    guard let evidence = current?.receipt(reply, action: id),
                          let raw = (reply["serverReceipt"] as? [String:Any])?["id"] as? String,
                          let receiptID = UUID(uuidString: raw), seenReceipts.insert(receiptID).inserted else { throw DirectError.invalid }
                    observation.invalidate()
                    receipt = (isTest ? "Kun lokal prøve · " : "") + evidence
                    steps = Array((steps + [receipt]).suffix(40))
                }
            } catch { status = error.localizedDescription; live = false }
        }
    }
}

private struct BrowserChecklist {
    enum Field: String, CaseIterable {
        case name = "Navn", email = "E-mail", phone = "Telefon", address = "Adresse"
        case postcode = "Postnummer", city = "By", message = "Besked", date = "Dato"
        case amount = "Beløb", recipient = "Modtager", terms = "Vilkår"
    }
    var fields: [Field] = []
    var position = 0

    var title: String {
        guard fields.indices.contains(position) else { return "Felter gennemgået · intet sendt af tjeklisten" }
        return "Tjek " + String(position + 1) + "/" + String(fields.count) + " · " + fields[position].rawValue
    }

    mutating func restore(_ key: String) {
        let saved = UserDefaults.standard.stringArray(forKey: key) ?? []
        fields = saved.prefix(20).compactMap { Field(rawValue: $0) }
        position = 0
    }

    func save(_ key: String) {
        UserDefaults.standard.set(fields.map { $0.rawValue }, forKey: key)
    }
}

private struct BrowserChecklistEditor: View {
    @Binding var review: BrowserChecklist
    let storageKey: String
    @State private var feedback = ""

    var body: some View {
        Section("Browserforløb · manuel kontrol") {
            Text("Gem kun rækkefølgen af felttyper på denne iPhone. Kontrollér værdierne på skrivebordet. Tjeklisten klikker, udfylder og sender aldrig noget.")
                .font(.footnote)
            ForEach(review.fields.indices, id: \.self) { i in
                Label(review.fields[i].rawValue, systemImage: i < review.position ? "checkmark.circle.fill" : i == review.position ? "arrow.right.circle" : "circle")
            }
            .onDelete { offsets in
                review.fields.remove(atOffsets: offsets)
                review.position = 0
                feedback = "Ændring ikke gemt"
            }
            Menu("Tilføj felt") {
                ForEach(BrowserChecklist.Field.allCases, id: \.self) { field in
                    Button(field.rawValue) {
                        guard review.fields.count < 20 else { return }
                        review.fields.append(field)
                        review.position = 0
                        feedback = "Ændring ikke gemt"
                    }
                }
            }.disabled(review.fields.count >= 20)
            if !review.fields.isEmpty {
                Text(review.title).font(.headline)
                Button("Jeg har kontrolleret feltet") {
                    if review.position < review.fields.count { review.position += 1 }
                }.disabled(review.position >= review.fields.count)
                Button("Gennemgå fra start") { review.position = 0 }
                Button("Gem forløb til denne bot og PC") {
                    review.save(storageKey)
                    feedback = "Gemt lokalt. Åbn skrivebordet igen for at genbruge listen."
                }
            }
            Button("Slet forløbet fra iPhone", role: .destructive) {
                UserDefaults.standard.removeObject(forKey: storageKey)
                review = BrowserChecklist()
                feedback = "Forløb slettet"
            }
            if !feedback.isEmpty { Text(feedback).font(.footnote) }
        }
    }
}
#endif
