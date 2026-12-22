import SwiftUI
import Security

private enum ServerKey {
    static func access(_ address: String, save: String? = nil, remove: Bool = false) throws -> String? {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "FadedAI.Test.Server", kSecAttrAccount as String: address]
        if remove {
            let code = SecItemDelete(query as CFDictionary)
            guard code == errSecSuccess || code == errSecItemNotFound else { throw URLError(.noPermissionsToReadFile) }
            return nil
        }
        if let save {
            let values: [String: Any] = [kSecValueData as String: Data(save.utf8),
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            var code = SecItemUpdate(query as CFDictionary, values as CFDictionary)
            if code == errSecItemNotFound {
                code = SecItemAdd(query.merging(values) { _, value in value } as CFDictionary, nil)
            }
            guard code == errSecSuccess else { throw URLError(.cannotWriteToFile) }
            return nil
        }
        query[kSecReturnData as String] = true
        var data: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &data) == errSecSuccess,
              let bytes = data as? Data else { return nil }
        return String(data: bytes, encoding: .utf8)
    }
}

private final class RoomRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct LabCloudroom: View {
    let localAI: Bool
    let owner: UUID
    let useAnswer: ((String) -> Void)?
    private var keyID: String { "\(owner).\(localAI).\(address)" }
    init(owner: UUID, localAI: Bool = false, draft: String = "", useAnswer: ((String) -> Void)? = nil) {
        self.owner = owner
        self.localAI = localAI
        self.useAnswer = useAnswer
        _prompt = State(initialValue: draft)
        _address = State(initialValue: "https://lydonvanbeek.tail626b80.ts.net:\(localAI ? 8443 : 8444)")
    }
    @State private var answer = ""
    @Environment(\.scenePhase) private var phase
    @State private var models: [String] = []
    @State private var receipt: String?
    private struct Receipt: Decodable { let state: String }
    private struct Session: Decodable, Identifiable {
        let session_id: String
        let harness: String?
        let state: String
        var id: String { session_id }
    }
    private struct Listing: Decodable { let sessions: [Session] }
    @State private var address = ""
    @State private var token = ""
    @State private var sessions: [Session] = []
    @State private var selected = ""
    @State private var prompt = ""
    @State private var notice = ""
    @State private var busy = false
    @State private var connected = false
    @State private var retryConnection = false
    @State private var requestID = UUID().uuidString

    var body: some View {
        BridgePanel(owner: owner, cloud: !localAI, text: prompt, useAnswer: useAnswer)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { directPanel } label: {
                        Image(systemName: "gearshape")
                    }.accessibilityLabel("Avanceret direkte forbindelse")
                }
            }
    }

    private var directPanel: some View {
        Form {
            Section("Direkte forbindelse med separat nøgle") {
                Label(localAI ? "PC · LocalAI" : "PC · Cloudroom", systemImage: "desktopcomputer")
                if localAI && connected {
                    Text(selected.isEmpty ? "Vælg først en model" : selected).font(.headline)
                }
                if busy { ProgressView("Kontakter serveren") }
                Text("Når du lukker, bruges chattens tidligere valg igen.").font(.footnote)
            }
            if connected {
                Section(address) {
                    Button(localAI ? "Opdatér modeller" : "Opdatér sessioner") { run(send: false) }
                    Button("Afbryd forbindelse") {
                        do { _ = try ServerKey.access(keyID, remove: true) }
                        catch { notice = "Kunne ikke fjerne nøglen."; return }
                        answer = ""
                        connected = false
                        retryConnection = false
                        sessions = []
                        models = []
                        receipt = nil
                        prompt = ""
                        selected = ""
                        token = ""
                        notice = ""
                    }
                }
                Section(localAI ? "Prøv et spørgsmål uden historik" : "Agent på serveren") {
                    if localAI {
                        Picker("Model", selection: Binding(get: { selected }, set: { if !busy { selected = $0 } })) {
                            Text("Vælg model").tag("")
                            ForEach(models, id: \.self) { Text($0).tag($0) }
                        }
                        if models.isEmpty { Text("Ingen modeller tilgængelige med denne nøgle.") }
                    } else {
                    Picker("Session", selection: $selected) {
                        Text("Vælg session").tag("")
                        ForEach(sessions) { item in
                            Text("\(item.harness ?? "Agent") · \(item.state) · \(item.id)").tag(item.id)
                        }
                    }
                    Button("Opret Codex-session") { run(send: false, create: true) }
                    if receipt != nil { Button("Tjek opgavens status") { run(send: false, check: true) } }
                    }
                    TextField("Opgave til agenten", text: $prompt, axis: .vertical)
                    Button(localAI ? "Spørg modellen" : "Send til valgt agent") { run(send: true) }
                        .disabled(selected.isEmpty || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || prompt.utf8.count > 32768)
                }
            } else {
                Section(localAI ? "LocalAI" : "Cloudroom Core") {
                    Text(address).font(.footnote)
                    SecureField(localAI ? "LocalAI-klientnøgle" : "Cloudroom-token", text: $token)
                    Button(localAI ? "Hent modelliste direkte" : "Forbind og hent sessioner") { run(send: false) }.disabled(token.isEmpty)
                    Text("Nøglen gemmes i iPhones nøglering for denne bot. Kræver Tailscale og en tændt PC.").font(.footnote)
                }
            }
            if busy { ProgressView() }
            if !answer.isEmpty {
                Text(answer).textSelection(.enabled)
                if let useAnswer { Button("Brug svar som kladde") { useAnswer(answer) } }
            }
            if !notice.isEmpty { Text(notice) }
        }
        .disabled(busy)
        .task(id: phase) {
            guard phase == .active else { return }
            if token.isEmpty { token = (try? ServerKey.access(keyID)) ?? "" }
            if !token.isEmpty && !busy { run(send: false) }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                if !busy && retryConnection && !token.isEmpty { run(send: false) }
            }
        }
        .onChange(of: prompt) { requestID = UUID().uuidString }
        .onChange(of: selected) { requestID = UUID().uuidString; receipt = nil; notice = "" }
        .navigationTitle(localAI ? "LocalAI" : "Cloudroom")
    }

    private func run(send: Bool, check: Bool = false, create: Bool = false) {
        guard !busy, let base = URL(string: address), base.scheme == "https",
              base.host != nil, base.user == nil, base.password == nil, base.query == nil,
              base.fragment == nil, token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            notice = "Kontrollér HTTPS-adressen og din token."
            return
        }
        var url = base.appending(path: "v1/sessions")
        if localAI {
            url = base.appending(path: send ? "v1/chat/completions" : "v1/models")
        } else if send || check {
            guard selected.range(of: #"^cr_[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else {
                notice = "Ugyldigt sessions-id."
                return
            }
            if check, let receipt { url.append(path: selected + "/requests/" + receipt) }
            else { url.append(path: selected + "/prompts") }
        }
        var request = URLRequest(url: url, timeoutInterval: localAI && send ? 150 : 25)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if create {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONEncoder().encode(["request_id": requestID, "harness": "codex"])
        } else if send {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if localAI {
                request.httpBody = try? LocalAIWire.body(model: selected, text: prompt)
            } else {
                receipt = requestID
                request.httpBody = try? JSONEncoder().encode(["text": prompt, "request_id": requestID])
            }
            guard let body = request.httpBody, body.count <= 65536 else { notice = "Forkort beskeden."; return }
        }
        busy = true
        if localAI && send { answer = "" }
        notice = ""
        Task { @MainActor in
            let client = URLSession(configuration: .ephemeral, delegate: RoomRedirectGuard(), delegateQueue: nil)
            defer { client.invalidateAndCancel(); busy = false }
            do {
                let (bytes, response) = try await client.bytes(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode
                if status == 401 || status == 403 {
                    retryConnection = false
                    token = ""
                    connected = false
                    notice = "Serveren afviste adgangen. Kontrollér din nøgle."
                    return
                }
                guard status == (create || (send && !localAI) ? 202 : 200) else { throw URLError(.badServerResponse) }
                if localAI && send {
                    var stream = LocalAIWire.Stream()
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        try stream.receive(line)
                        if stream.text != answer { answer = stream.text }
                        if stream.finished { break }
                    }
                    if !stream.finished || stream.truncated { notice = "Svaret blev afbrudt." }
                    else if answer.isEmpty { notice = "Modellen gav et tomt svar." }
                    return
                }
                var data = Data()
                for try await byte in bytes {
                    guard data.count < 8_388_608 else { throw URLError(.dataLengthExceedsMaximum) }
                    data.append(byte)
                }
                if create {
                    requestID = UUID().uuidString
                    notice = "Anmodningen er modtaget. Opdatér sessionerne for at se resultatet."
                } else if localAI {
                    models = try LocalAIWire.models(data)
                    if !models.contains(selected) { selected = "" }
                    connected = true
                } else if check {
                    let result = try JSONDecoder().decode(Receipt.self, from: data)
                    notice = "Opgavestatus · " + result.state
                } else if send {
                    notice = "Serveren har modtaget opgaven. Opdatér for at følge agentens status."
                    prompt = ""
                } else {
                    sessions = try JSONDecoder().decode(Listing.self, from: data).sessions
                    if !sessions.contains(where: { $0.id == selected }) { selected = "" }
                    connected = true
                }
                retryConnection = false
                if connected && !send && !check && !create {
                    do { _ = try ServerKey.access(keyID, save: token) }
                    catch { notice = "Forbundet, men nøglen kunne ikke gemmes." }
                }
            } catch {
                if let failure = error as? URLError,
                   [.timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed].contains(failure.code) {
                    retryConnection = true
                    connected = false
                    notice = "Forbindelsen blev afbrudt. Prøver igen om 30 sekunder. Opgaver sendes aldrig igen automatisk."
                    return
                }
                retryConnection = false
                if localAI { notice = "LocalAI kunne ikke svare. Tjek server, nøgle og model." }
                else if check { notice = "Kunne ikke hente opgavens status." }
                else { notice = send ? "Modtagelsen er ukendt. Tjek opgavens status før nyt forsøg." : "Kunne ikke hente sessioner. Tjek serveren." }
            }
        }
    }
}
