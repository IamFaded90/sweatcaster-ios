#if canImport(SwiftUI)
import SwiftUI

@MainActor struct LabCloudView: View {
    let owner: UUID
    var initialProvider: LabCloudProvider? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var choices = LabCloudSettings()
    @State private var usage = LabCloudUsage()
    @State private var catalogs: [LabCloudProvider:LabCloud.Catalog] = [:]
    @State private var connected = Set<LabCloudProvider>()
    @State private var editor: LabCloudProvider = .openrouter
    @State private var key = ""
    @State private var checking: Task<Void,Never>?
    @State private var erase = false
    @State private var clearUsage = false
    @State private var notice = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Virker uden PC", systemImage:"iphone")
                    Text("Cloud kræver internet. Du vælger tjeneste for denne bot og godkender hver opgave før deling. Vælg iPhone for lokal behandling.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Allerede sat op på din PC?") {
                    NavigationLink("Hent eksisterende OpenRouter- eller NVIDIA-nøgle") {
                        LabComputerView(owner:owner).onDisappear { reload() }
                    }
                }
                accountSection
                modelSection
                usageSection
            }
            .navigationTitle("Cloud på iPhone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) {
                    Button("Luk") { dismiss() }
                }
                ToolbarItem(placement:.confirmationAction) {
                    Button("Gem") {
                        do {
                            try LabCloud.configure(owner:owner,settings:choices)
                            UserDefaults.standard.removeObject(forKey: "lab.pc.chat.v1." + owner.uuidString)
                            dismiss()
                        } catch { notice = error.localizedDescription }
                    }.disabled(checking != nil)
                }
            }
            .onAppear {
                choices = LabCloud.settings(owner:owner)
                editor = initialProvider ?? choices.provider ?? .openrouter
                reload()
            }
            .onDisappear { checking?.cancel(); key = "" }
            .alert("Cloud",isPresented:Binding(get:{ !notice.isEmpty },set:{ if !$0 { notice = "" } })) {
                Button("OK") { notice = "" }
            } message: { Text(notice) }
        }
    }

    private var accountSection: some View {
        Section {
            Picker("Nøgle til",selection:$editor) {
                ForEach(LabCloudProvider.allCases,id:\.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of:editor) { _,_ in key = "" }
            if let catalog = catalogs[editor] {
                Label("\(catalog.models.count) tekstmodeller", systemImage:"checkmark.circle")
                Text("Hentet \(catalog.checked.formatted(date:.abbreviated,time:.shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            } else if connected.contains(editor) {
                Label("Nøgle modtaget. Kontrollér adgangen.",systemImage:"key")
            }
            Link("Hent nøgle hos " + editor.title,destination:editor.accountURL)
            SecureField(connected.contains(editor) ? "Ny nøgle (valgfri)" : "API-nøgle",text:$key)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button {
                let input = key.trimmingCharacters(in:.whitespacesAndNewlines)
                let provider = editor
                key = ""
                checking = Task {
                    defer { checking = nil }
                    do {
                        try await LabCloud.refresh(owner:owner,provider:provider,newKey:input.isEmpty ? nil : input)
                        reload()
                        if !input.isEmpty && choices.provider == provider { choices.select(nil) }
                        notice = "Modellerne er hentet. Vælg udbyder under Modelvalg og tryk Gem."
                    } catch { if !Task.isCancelled { notice = error.localizedDescription } }
                }
            } label: {
                if checking != nil { ProgressView("Kontrollerer adgang") }
                else { Text(key.isEmpty ? "Kontrollér og hent modeller" : "Kontrollér og gem nøgle") }
            }
            .disabled(!connected.contains(editor) && key.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            if connected.contains(editor) {
                Button("Fjern nøgle til " + editor.title,role:.destructive) { erase = true }
                    .confirmationDialog("Fjern nøglen fra denne bot?",isPresented:$erase,titleVisibility:.visible) {
                        Button("Fjern nøgle",role:.destructive) {
                            do {
                                try LabCloud.disconnect(owner:owner,provider:editor)
                                key = ""
                                if choices.provider == editor { choices.select(nil) }
                                reload()
                            } catch { notice = error.localizedDescription }
                        }
                    } message: {
                        Text("Sletter nøglen og modellisten for " + editor.title + " fra denne bot. Din konto hos udbyderen og dagens forbrug bevares.")
                    }
            }
        } header: {
            Text("Forbind direkte")
        } footer: {
            Text("Nøglen gemmes straks i iPhones nøglering efter kontrol. Et nøgleskift kræver nyt modelvalg. Modeloversigten opdateres ved brug, når den er mindst en time gammel.")
        }
        .disabled(checking != nil)
    }

    private var modelSection: some View {
        Section {
            Toggle("Kun bekræftet gratis",isOn:$choices.freeOnly)
                .onChange(of:choices.freeOnly) { _,free in
                    if free && choices.provider == .nvidia { choices.select(nil) }
                }
            Picker("Brug",selection:Binding(get:{ choices.provider },set:{ choices.select($0) })) {
                Text("iPhone").tag(nil as LabCloudProvider?)
                ForEach(LabCloudProvider.allCases,id:\.self) { provider in
                    Text(provider.title).tag(Optional(provider))
                        .disabled(catalogs[provider] == nil || (choices.freeOnly && provider == .nvidia))
                }
            }
            if let provider = choices.provider, let catalog = catalogs[provider] {
                Picker("Model",selection:$choices.preferred) {
                    Text("Auto efter opgavens omfang").tag("")
                    if !choices.preferred.isEmpty && !catalog.models.contains(choices.preferred) {
                        Text("Utilgængelig · " + choices.preferred).tag(choices.preferred).disabled(true)
                    }
                    ForEach(catalog.models,id:\.self) { Text($0).tag($0) }
                }
                .onChange(of:choices.preferred) { _,model in
                    if choices.reserve == model { choices.reserve = "" }
                }
                Picker("Reserve",selection:$choices.reserve) {
                    Text("Stop ved fejl").tag("")
                    if !choices.reserve.isEmpty && !catalog.models.contains(choices.reserve) {
                        Text("Utilgængelig · " + choices.reserve).tag(choices.reserve).disabled(true)
                    }
                    ForEach(catalog.models.filter { $0 != choices.preferred },id:\.self) { Text($0).tag($0) }
                }
                Text("Ved en utilgængelig model kan den valgte reserve få samme opgave. Du ser begge navne før du godkender.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Modelvalg")
        } footer: {
            Text("OpenRouter er begrænset til gratis modeller. NVIDIA oplyser ingen sikker pris her og kræver, at du slår gratisfilteret fra. Kontrollér selv din kvote.")
        }
    }

    private var usageSection: some View {
        Section {
            Stepper("Højst \(choices.dailyCalls) kald pr. dag",value:$choices.dailyCalls,in:1...200)
            Stepper("Højst \(choices.outputLimit) svartokens pr. kald",value:$choices.outputLimit,in:256...4096,step:256)
            LabeledContent("Svar / forsøg",value:"\(usage.completed) / \(usage.attempts)")
            if usage.measured > 0 {
                LabeledContent("Tokens ind / ud",value:"\(usage.input) / \(usage.output)")
                Text("Målt for \(usage.measured) af \(usage.attempts) kald.").font(.caption)
            }
            if !usage.lastModel.isEmpty {
                Text("Seneste svar fra " + usage.lastModel).font(.footnote)
            }
            if usage.attempts > 0 {
                Button("Slet dagens forbrugstal",role:.destructive) { clearUsage = true }
                    .confirmationDialog("Slet forbrugstal?",isPresented:$clearUsage,titleVisibility:.visible) {
                        Button("Slet og nulstil",role:.destructive) {
                            do {
                                try LabCloud.eraseUsage(owner:owner)
                                reload()
                            } catch { notice = error.localizedDescription }
                        }
                    } message: {
                        Text("Nulstiller også bottens lokale dagsgrænse. Forbrug hos udbyderen ændres ikke.")
                    }
            }
        } header: {
            Text("Denne bot i dag")
        } footer: {
            Text("Også afbrudte kald og reservekald tæller. Grænsen gælder antal modelkald på denne iPhone, ikke din samlede regning.")
        }
    }

    private func reload() {
        usage = LabCloud.usage(owner:owner)
        connected = Set(LabCloudProvider.allCases.filter { LabCloud.hasKey(owner,$0) })
        catalogs.removeAll()
        for provider in connected { catalogs[provider] = LabCloud.catalog(owner,provider) }
    }
}
#endif
