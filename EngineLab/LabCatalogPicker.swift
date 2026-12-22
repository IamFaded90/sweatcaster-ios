#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI

@MainActor struct LabCatalogPicker: View {
    let owner:UUID
    let goal:String
    let generate:LabCatalogRouter.Generate?
    let onGrant:(LabServiceGrant) -> Void
    let initialID:String?
    let allowCloud:Bool
    let filter:UUID?
    @Environment(\.dismiss) private var dismiss
    @State private var blocked = Set<String>()
    @State private var choices = [LabCatalogEntry]()
    @State private var selected:LabCatalogEntry?
    @State private var suggested = Set<String>()
    @State private var query = ""
    @State private var notice = ""
    @State private var work:Task<Void,Never>?

    init(owner:UUID,goal:String,generate:LabCatalogRouter.Generate? = nil,initialID:String? = nil,filter:UUID? = nil,allowCloud:Bool = false,
         onGrant:@escaping (LabServiceGrant) -> Void) {
        self.owner = owner
        self.goal = goal
        self.generate = generate
        self.initialID = initialID
        self.allowCloud = allowCloud
        self.onGrant = onGrant
        self.filter = filter
    }

    private func load() {
        do {
            let accounts = try LabServices.accounts(owner).filter { filter == nil || filter == $0.id }
            choices = LabCatalogStore.entries(accounts,goal:goal)
            if let initialID, choices.contains(where:{ $0.id == initialID }) { suggested = [initialID] }
            blocked = Set(choices.filter { row in
                guard let tool = row.tool else { return false }
                return !LabToolChoice.allowed(owner, row.account, tool.name)
            }.map(\.id))
            suggested.subtract(blocked)
        } catch { notice = DirectError.storage.localizedDescription }
    }

    private var shown:[LabCatalogEntry] {
        let terms = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let rows = choices.filter { row in
            terms.isEmpty || [row.title,row.subtitle,row.detail].joined(separator:" ").localizedCaseInsensitiveContains(terms)
        }
        guard !suggested.isEmpty else { return rows }
        return rows.filter { suggested.contains($0.id) } + rows.filter { !suggested.contains($0.id) }
    }
    private func choose(_ generate:@escaping LabCatalogRouter.Generate) {
        work = Task { @MainActor in
            defer { work = nil }
            do {
                suggested = []
                let matches = try await LabCatalogRouter.choose(shown.filter { !blocked.contains($0.id) },goal:goal,generate:generate)
                suggested = Set((matches ?? []).map(\.id))
                if matches == nil { notice = "Modellen kunne ikke vælge sikkert. Vælg selv i listen." }
                else if suggested.isEmpty { notice = "Modellen foreslår at svare uden opslag." }
                else { notice = "Forslag øverst. Vælg selv, hvad du vil godkende." }
            } catch is CancellationError {} catch { notice = "Kunne ikke hente et lokalt forslag. Du kan vælge manuelt." }
        }
    }

    var body:some View {
        NavigationStack {
            List {
                if let generate, !goal.isEmpty, !choices.isEmpty {
                    Section {
                        if work != nil {
                            Button("Stop forslaget") { work?.cancel() }
                        } else {
                            Button { choose(generate) } label: { Label("Foreslå med modellen på iPhone",systemImage:"sparkles") }
                                .disabled(shown.isEmpty)
                        }
                    } footer: {
                        Text("Kun din kladde og op til 20 korte beskrivelser bruges lokalt. Ingen opslag endnu.")
                    }
                }
                if !notice.isEmpty { Text(notice).font(.callout) }
                if choices.isEmpty {
                    ContentUnavailableView("Ingen værktøjer",systemImage:"link",description:Text("Tilføj en konto i Forbindelser for denne bot."))
                } else if shown.isEmpty {
                    ContentUnavailableView.search(text:query)
                } else {
                    Section("Vælg ét opslag") {
                        ForEach(shown) { entry in
                            Button { selected = entry } label: {
                                VStack(alignment:.leading,spacing:4) {
                                    HStack {
                                        if suggested.contains(entry.id) { Image(systemName:"sparkles").accessibilityLabel("Foreslået") }
                                        Text(entry.title).font(.headline)
                                    }
                                    Text(entry.subtitle).font(.subheadline)
                                    if !entry.detail.isEmpty { Text(entry.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                                }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,4).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(work != nil || blocked.contains(entry.id))
                            if let tool = entry.tool {
                                Toggle("Tillad for denne bot", isOn: Binding(get: { !blocked.contains(entry.id) }, set: { enabled in
                                    LabToolChoice.set(enabled, owner, entry.account, tool.name)
                                    if enabled { blocked.remove(entry.id) }
                                    else { blocked.insert(entry.id); suggested.remove(entry.id) }
                                })).font(.caption).disabled(work != nil)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Værktøjer").navigationBarTitleDisplayMode(.inline)
            .searchable(text:$query,prompt:"Søg i denne bots forbindelser")
            .onAppear { load() }.onDisappear { work?.cancel() }
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Luk") { dismiss() } } }
            .sheet(item:$selected) { entry in
                LabCatalogApproval(owner:owner,entry:entry,goal:goal,generate:generate,allowCloud:allowCloud) { grant in
                    selected = nil
                    onGrant(grant)
                    dismiss()
                }
            }
        }
    }
}

@MainActor private struct LabCatalogApproval:View {
    let owner:UUID
    let entry:LabCatalogEntry
    let goal:String
    let generate:LabCatalogRouter.Generate?
    let allowCloud:Bool
    let confirm:(LabServiceGrant) -> Void
    @State private var proposal:LabCloudFields?
    @Environment(\.dismiss) private var dismiss
    @State private var values = [String:String]()
    @State private var useJSON = false
    @State private var json = "{}"
    @State private var note = ""
    @State private var work:Task<Void,Never>?

    private var arguments:String? {
        guard let tool = entry.tool else { return "{}" }
        return useJSON ? try? tool.canonical(json) : tool.arguments(values)
    }
    private func grant() {
        guard let arguments else { return }
        do {
            let row = try LabServices.current(owner,entry.account)
            if let tool = entry.tool, !LabToolChoice.allowed(owner,entry.account,tool.name) { throw LabToolChoice.Blocked() }
            if let tool = entry.tool, !row.tools.contains(tool) { throw DirectError.changed }
            confirm(.init(owner:owner,row:row,tool:entry.tool,arguments:arguments))
        } catch { note = "Forbindelsen er ændret. Luk og åbn listen igen." }
    }
    private func prepare(_ tool:LabMCPTool,cloud:LabCloudRun? = nil,make:@escaping @MainActor () async throws -> String) {
        proposal = nil
        work = Task { @MainActor in
            defer { work = nil }
            do {
                let draft = try await make()
                try Task.checkCancellation()
                json = draft
                if let form = tool.fieldStrings(draft) { values = form; useJSON = false }
                else { useJSON = true }
                note = "Forslag fra \(cloud?.label ?? "iPhone"). Kontrollér alle felter før godkendelse."
            } catch is CancellationError {} catch { note = "Forslaget kunne ikke bruges. Udfyld felterne manuelt." }
        }
    }
    var body:some View {
        NavigationStack {
            Form {
                Section("Modtager") {
                    Text(entry.subtitle).font(.headline)
                    Text(entry.title)
                    if let tool = entry.tool {
                        if case let .get(path) = tool.route { Text("GET " + path).font(.caption.monospaced()) }
                        if case let .composio(version) = tool.route { Text("Via Composio · " + version).font(.caption) }
                        if let url = entry.endpoint { Text(url).font(.caption.monospaced()).textSelection(.enabled) }
                    }
                    if !entry.detail.isEmpty { Text(entry.detail).font(.subheadline).foregroundStyle(.secondary) }
                }
                if let tool = entry.tool, !tool.fields.isEmpty {
                    Section("Felter") {
                        if work != nil {
                            Button("Stop forslaget") { work?.cancel() }
                        } else if let proposal {
                            Text(verbatim:proposal.run.destination).font(.headline)
                            Text("Kun beskeden, værktøjsnavnet, feltnavne og typer deles til forslaget. Ingen opslag endnu.").font(.footnote)
                            Text(verbatim:proposal.goal)
                            Text(verbatim:proposal.preview).font(.footnote.monospaced())
                            Button("Del til feltforslag") {
                                prepare(tool,cloud:proposal.run) { try await proposal.confirmedDraft() }
                            }
                            Button("Annuller forslag") { self.proposal = nil }
                        } else if !goal.isEmpty {
                            if let generate {
                                Button("Foreslå felter lokalt") {
                                    prepare(tool) { try await LabCatalogRouter.draft(tool,goal:goal,generate:generate) }
                                }
                            }
                            if allowCloud {
                                Button("Gennemgå feltforslag med Cloud") {
                                    do { proposal = try LabCloudFields(owner:owner,entry:entry,goal:goal) }
                                    catch { note = "Cloud-forslag er ikke tilgængeligt for disse felter. Udfyld dem manuelt." }
                                }
                            }
                        }
                        Group {
                            Toggle("Redigér JSON",isOn:Binding(get:{useJSON},set:{ enabled in
                                if enabled {
                                    guard let entered = tool.arguments(values) else {
                                        if !values.isEmpty { note = "Kontrollér felterne inden skift til JSON."; return }
                                        json = "{}"; useJSON = true; return
                                    }
                                    json = entered
                                } else {
                                    guard let form = tool.fieldStrings(json) else {
                                        if json.trimmingCharacters(in:.whitespacesAndNewlines) == "{}" {
                                            values = [:]; useJSON = false; return
                                        }
                                        note = "Værdierne kan ikke vises som felter. Behold eller ret JSON."
                                        return
                                    }
                                    values = form
                                }
                                useJSON = enabled
                            }))
                            if useJSON {
                                TextField("JSON",text:$json,axis:.vertical).font(.body.monospaced())
                            } else {
                                ForEach(tool.fields.keys.sorted(),id:\.self) { key in
                                    field(key,tool)
                                }
                            }
                            DisclosureGroup("Se inputkrav") { Text(tool.schema).font(.caption.monospaced()).textSelection(.enabled) }
                        }.disabled(work != nil).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
                Section {
                    if !note.isEmpty { Text(note).font(.callout) }
                    if entry.tool != nil {
                        Text("Disse felter sendes én gang").font(.headline)
                        if let arguments { Text(arguments).font(.body.monospaced()).textSelection(.enabled) }
                        else { Text("Kontrollér obligatoriske felter (*) og datatyper.").foregroundStyle(.orange) }
                        Text(entry.tool?.route?.isHTTPGet == true ?
                             "Dette er et GET-opslag. Godkend kun en tjeneste, du stoler på." :
                             "Udbyderen angiver, at handlingen kun læser. Giv kun adgang til en tjeneste, du stoler på.").font(.footnote)
                    } else {
                        Text("Botten må læse fra denne konto til næste opgave. Ved Gmail kan den søge og læse beskeder.").font(.footnote)
                    }
                    Button("Tillad i næste opgave") { grant() }.disabled(arguments == nil || work != nil || proposal != nil)
                } footer: {
                    Text("Ingen afsendelse nu. Resultatet gemmes lokalt i samtalen.")
                }
            }
            .navigationTitle("Godkend opslag").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Annuller") { dismiss() } } }
            .onDisappear { work?.cancel() }
        }
    }

    @ViewBuilder private func field(_ key:String,_ tool:LabMCPTool) -> some View {
        let item = tool.fields[key] ?? [:]
        let label = key + (tool.required.contains(key) ? " *" : "")
        let type = item["type"] as? String ?? ""
        let value = Binding(get:{ values[key] ?? "" },set:{ values[key] = $0 })
        if let options = item["enum"] as? [String] ?? (type == "boolean" ? ["true","false"] : nil) {
            Picker(label,selection:value) {
                Text("Vælg").tag("")
                ForEach(options,id:\.self) { Text($0).tag($0) }
            }
        } else {
            VStack(alignment:.leading,spacing:4) {
                Text(label).font(.subheadline.bold())
                TextField(["array","object"].contains(type) ? "JSON · " + type : type,text:value,axis:.vertical)
            }
        }
    }
}
#endif
