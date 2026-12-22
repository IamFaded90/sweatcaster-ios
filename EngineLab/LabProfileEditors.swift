import SwiftUI
import PhoneAgentCore
import UniformTypeIdentifiers

struct LabSkills: View {
    @ObservedObject var chat:LabChat
    @State private var draft = LabSkill()
    @State private var removing:LabSkill?
    @State private var importing = false
    @State private var replacement:LabSkill?
    @State private var imported = false
    @State private var filling: LabSkill?
    @State private var toolOwner: UUID?
    @State private var toolThread: UUID?
    @State private var toolProblem = ""
    @State private var values: [String: String] = [:]
    private var skills:[LabSkill] { chat.bot.skills ?? [] }
    private func save(_ items:[LabSkill]) -> Bool {
        let id = chat.bot.id
        return chat.navigate { try $0.editBot(id) { $0.skills = items } }
    }
    private func persist(_ previous:LabSkill?) {
        var list = skills
        if let previous, let i = list.firstIndex(where:{ $0 == previous }) {
            draft.id = previous.id
            list[i] = draft
        } else if previous == nil { list.append(draft) }
        else { chat.notice = "Metoden er ændret. Åbn den igen."; return }
        if save(list) { draft = LabSkill(); imported = false }
    }
    var body: some View {
        List {
            Section {
                Button("Importér SKILL.md",systemImage:"square.and.arrow.down") { importing = true }
                if imported {
                    Label("Gennemgå teksten. Metoden er slået fra, indtil du aktiverer den. Scripts og kontoadgang medfølger aldrig.",systemImage:"shield").font(.footnote)
                }
            }
            Section(skills.contains(where:{ $0.id == draft.id }) ? "Ret metode" : "Ny metode") {
                TextField("Navn",text:$draft.name)
                TextField("Brug ved …",text:Binding(get:{draft.summary ?? ""},set:{ draft.summary = $0 }),axis:.vertical)
                TextField("Hvornår og hvordan skal metoden bruges?",text:$draft.instructions,axis:.vertical).lineLimit(3...10)
                Text("Skriv fx {{emne}} i metoden for at få et felt, du kan udfylde ved brug.").font(.footnote)
                Toggle("Aktiv",isOn:$draft.enabled)
                Button("Gem metode") {
                    draft.name = draft.name.trimmingCharacters(in:.whitespacesAndNewlines)
                    draft.instructions = draft.instructions.trimmingCharacters(in:.whitespacesAndNewlines)
                    guard !LabSkill.containsSecret(draft.markdown) else { chat.notice = "Fjern nøgler og adgangskoder fra metoden."; return }
                    let old = skills.first { $0.id == draft.id } ?? skills.first { $0.name.caseInsensitiveCompare(draft.name) == .orderedSame }
                    if let old, old.id != draft.id || old.substantialLoss(after:draft.instructions) { replacement = old }
                    else { persist(old) }
                }.disabled(draft.name.isEmpty || draft.instructions.isEmpty)
                Button("Ryd felter") { draft = LabSkill(); imported = false }
                Text("Højst fem aktive metoder. De vejleder modellen i nye beskeder og giver aldrig adgang til en konto.").font(.footnote)
                Text("Lange metoder vælges efter emne. Kun begyndelsen bruges, hvis der mangler plads i modellen. Sæt det vigtigste først.").font(.footnote)
            }
            ForEach(skills) { skill in
                Section(skill.name) {
                    if let summary = skill.summary { Text(verbatim:summary).font(.footnote) }
                    Text(verbatim:skill.instructions).lineLimit(5)
                    Button("Brug opskrift …") {
                        toolOwner = chat.bot.id
                        toolThread = chat.bot.selected
                        values = [:]
                        toolProblem = ""
                        filling = skill
                    }
                    Toggle("Aktiv",isOn:Binding(get:{skill.enabled},set:{ value in
                        var list = skills
                        if let i = list.firstIndex(where:{ $0.id == skill.id }) {
                            list[i].enabled = value
                            if save(list), draft.id == skill.id { draft.enabled = value }
                        }
                    }))
                    Button("Rediger") { draft = skill; imported = false }
                    ShareLink("Del som Markdown",item:skill.markdown).disabled(LabSkill.containsSecret(skill.markdown))
                    Button("Slet metode",role:.destructive) { removing = skill }
                }
            }
        }.navigationTitle("Skills")
         .sheet(item: $filling) { skill in
             let recipe = LabRecipe(skill.instructions)
             NavigationStack {
                 Form {
                     ForEach(recipe.fields, id: \.self) { name in
                         TextField(name, text: Binding(get: { values[name] ?? "" }, set: { values[name] = $0 }), axis: .vertical)
                     }
                     if let preview = recipe.fill(values) {
                         Section("Din kladde") { Text(verbatim: preview) }
                     }
                     Section("Kør som lokalt tekstværktøj") {
                         Text("Sender den viste tekst til den valgte model i denne tråd. Ingen scripts eller ny kontoadgang. Resultatet ses i chatten.").font(.footnote)
                         Button("Kør på iPhone") {
                             guard toolOwner == chat.bot.id, toolThread == chat.bot.selected,
                                   !chat.busy, chat.draft.isEmpty, skills.contains(skill), skill.enabled,
                                   chat.current != nil, chat.cloudLabel == nil, chat.connection == nil,
                                   !chat.web, chat.attachment == nil, chat.revise == nil,
                                   chat.bot.thread.handoff == nil,
                                   let text = recipe.fill(values), !LabSkill.containsSecret(text),
                                   (1...8000).contains(text.trimmingCharacters(in:.whitespacesAndNewlines).count)
                             else {
                                 toolProblem = "Tjek aktiv metode, felter, tom kladde og lokal model uden bilag eller forbindelser."
                                 return
                             }
                             chat.draft = text
                             chat.send()
                             filling = nil
                         }.disabled(!skill.enabled || chat.busy || recipe.fill(values) == nil)
                         if !skill.enabled { Text("Aktivér metoden efter gennemgang for at køre den.") }
                         if !toolProblem.isEmpty { Text(toolProblem).foregroundStyle(.secondary) }
                     }
                     Button("Føj til chatkladden") {
                         guard let result = recipe.fill(values) else { return }
                         if !chat.draft.isEmpty { chat.draft += "\n\n" }
                         chat.draft += result
                         filling = nil
                     }.disabled(recipe.fill(values) == nil || chat.busy)
                 }
                 .navigationTitle(skill.name)
                 .toolbar { Button("Luk") { filling = nil } }
             }
         }
         .fileImporter(isPresented:$importing,allowedContentTypes:[.plainText,UTType(filenameExtension:"md") ?? .text]) { result in
             do {
                 let url = try result.get()
                 let access = url.startAccessingSecurityScopedResource()
                 defer { if access { url.stopAccessingSecurityScopedResource() } }
                 let f = try FileHandle(forReadingFrom:url)
                 defer { try? f.close() }
                 draft = try LabSkill.parse(f.read(upToCount:65537) ?? Data())
                 imported = true
             } catch { chat.notice = error.localizedDescription }
         }
         .alert("Erstat den gemte metode?",isPresented:Binding(get:{replacement != nil},set:{if !$0 {replacement = nil}}),presenting:replacement) { old in
             Button("Erstat",role:.destructive) { persist(old) }
             Button("Annuller",role:.cancel) {}
         } message: { old in Text("Metoden \(old.name) findes allerede, eller rettelsen fjerner meget af teksten. Kontrollér indholdet først.") }
         .alert("Slet metode fra denne bot?",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing = nil}}),presenting:removing) { skill in
             Button("Slet",role:.destructive) {
                 if save(skills.filter { $0.id != skill.id }), draft.id == skill.id { draft = LabSkill() }
             }
             Button("Annuller",role:.cancel) {}
         }
    }
}

struct LabMemory: View {
    @ObservedObject var chat:LabChat
    @State private var editing:AgentFact?
    @State private var text = ""
    @State private var scope = AgentFact.Scope.owner
    @State private var removing:AgentFact?
    @State private var source:UUID?
    var body: some View {
        List {
            Section(editing == nil ? "Nyt minde" : "Ret minde") {
                if editing == nil {
                    Picker("Knyt til opgave",selection:$source) {
                        Text("Vælg opgave").tag(nil as UUID?)
                        ForEach(chat.ownerRows.reversed(),id:\.id) { item in
                            Text(item.goal).lineLimit(2).tag(Optional(item.id))
                        }
                    }
                    Text("Mindet slettes med opgaven. Du kan også vælge bogmærket under et svar.").font(.footnote)
                } else {
                    Picker("Adgang",selection:$scope) {
                        ForEach(AgentFact.Scope.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                    }
                }
                TextField("Hvad må botten huske?",text:$text,axis:.vertical)
                Button("Gem") {
                    if let editing { chat.changeFact(editing,text:text,scope:scope) }
                    else if let item = chat.ownerRows.first(where:{ $0.id == source }) { chat.remember(text,item:item) }
                    if chat.notice.isEmpty { reset() }
                }.disabled(text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || (editing == nil && source == nil))
                if editing != nil { Button("Annuller") { reset() } }
            }
            Section("Kun hos \(chat.bot.name)") {
                let groups = Dictionary(grouping: chat.facts) {
                    $0.text.split(whereSeparator: { $0.isWhitespace }).joined(separator:" ").lowercased()
                }
                ForEach(chat.facts) { fact in
                    VStack(alignment:.leading,spacing:6) {
                        Text(fact.text)
                        Text((fact.scope ?? .owner).rawValue).font(.caption).foregroundStyle(.secondary)
                        Text((fact.modified == nil ? "Gemt " : "Ændret ") +
                             fact.version.formatted(date:.abbreviated,time:.shortened))
                            .font(.caption).foregroundStyle(.secondary)
                        if let source = chat.rows.first(where: { $0.id == fact.taskID && $0.owner == chat.bot.id }) {
                            DisclosureGroup("Hvor kommer det fra?") {
                                Text(verbatim:String(source.goal.prefix(240))).font(.callout)
                            }
                        }
                        if (groups[fact.text.split(whereSeparator: { $0.isWhitespace }).joined(separator:" ").lowercased()]?.count ?? 0) > 1 {
                            Label("Samme tekst er gemt flere gange. Tjek hvor den må bruges.",systemImage:"doc.on.doc")
                                .font(.caption)
                        }
                        HStack {
                            Button("Rediger") { editing = fact; text = fact.text; scope = fact.scope ?? .owner }
                            Spacer()
                            Button("Glem",role:.destructive) { removing = fact }
                        }.buttonStyle(.borderless)
                    }
                }
            }
        }.navigationTitle("Hukommelse")
        .alert("Glem dette minde?",isPresented:Binding(get:{ removing != nil },set:{ if !$0 { removing = nil } }),presenting:removing) { fact in
            Button("Glem",role:.destructive) { chat.forget(fact); if editing?.id == fact.id { reset() } }
            Button("Annuller",role:.cancel) {}
        } message: { _ in Text("Den oprindelige samtale bevares.") }
    }
    private func reset() { editing = nil; text = ""; source = nil; scope = .owner }
}

struct LabQueueView: View {
    @ObservedObject var chat:LabChat
    @Environment(\.dismiss) private var dismiss
    private var queue:[LabQueued] { chat.bot.thread.queue ?? [] }
    private func save(_ items:[LabQueued]) -> Bool {
        let id = chat.bot.selected
        return chat.navigate { try $0.editThread(id) { $0.queue = items } }
    }
    var body:some View {
        NavigationStack {
            List {
                Text("Åbn en kladde, når du er klar. Adgange og bilag følger aldrig med.").font(.footnote)
                ForEach(queue) { item in
                    VStack(alignment:.leading) {
                        Text(item.text)
                        HStack {
                            Button("Åbn kladde") {
                                if save(queue.filter { $0.id != item.id }) { chat.draft = item.text; dismiss() }
                            }.disabled(!chat.draft.isEmpty || chat.attachment != nil || chat.revise != nil || chat.connection != nil || chat.web)
                            Spacer()
                            Button("Slet",role:.destructive) { _ = save(queue.filter { $0.id != item.id }) }
                        }.buttonStyle(.borderless)
                    }
                }.onMove { from,to in
                    var list = queue
                    list.move(fromOffsets:from,toOffset:to)
                    _ = save(list)
                }
            }.navigationTitle("Beskeder i kø")
             .toolbar {
                 ToolbarItem(placement:.cancellationAction) { Button("Luk") { dismiss() } }
                 ToolbarItem(placement:.primaryAction) { EditButton() }
             }
        }
    }
}

struct LabPlans: View {
    @ObservedObject var chat:LabChat
    let leave: () -> Void
    @State private var prompt = ""
    @State private var daily = false
    @State private var automatic = false
    @State private var date = Date().addingTimeInterval(3600)
    @State private var pending = false
    @State private var removing:LabPlan?
    private var plans:[LabPlan] { chat.bot.plans ?? [] }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            Toggle("Kør automatisk på iPhone",isOn:$automatic).disabled(chat.current == nil || !chat.bot.access.reminders)
            Text(automatic ? "Kører i en ny tråd med \(chat.current?.name ?? "den valgte model"), når denne bot er åben, modellen er valgt, og chatten er ledig. Ingen web-, konto- eller cloudadgang. Ved lukket app venter opgaven til næste åbning." : "Telefonen minder dig om opgaven. Du starter den selv og vælger eventuel adgang i chatten.").font(.footnote).foregroundStyle(.secondary)
            if let methods = chat.bot.skills, !methods.isEmpty {
                Menu("Planlæg en gemt metode", systemImage: "calendar.badge.plus") {
                    ForEach(methods) { method in
                        Button(method.name) {
                            prompt = method.name + "\n" + method.instructions
                            automatic = false
                        }.disabled(!prompt.isEmpty || LabSkill.containsSecret(method.instructions))
                    }
                }
                Text("Start med et tomt felt. Planen gemmer en kopi. Udfyld felter og vælg påmindelse eller lokal kørsel før du gemmer.").font(.footnote)
            }
            TextField("Opgave til \(chat.bot.name)",text:$prompt,axis:.vertical).textFieldStyle(.roundedBorder)
            Toggle("Hver dag",isOn:$daily)
            DatePicker("Tid",selection:$date,displayedComponents:daily ? [.hourAndMinute] : [.date,.hourAndMinute])
            Button(automatic ? "Planlæg lokalt" : "Tilføj påmindelse",systemImage:"bell.badge") { add() }
                .buttonStyle(.borderedProminent).disabled(pending || prompt.contains("{{") || prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || prompt.count > 8000 || (!daily && date <= Date()) || (automatic && (chat.current == nil || !chat.bot.access.reminders)))
            ForEach(plans) { plan in
                Divider()
                Text(plan.prompt).font(.headline)
                Text(plan.daily ? "Daglig · " + plan.date.formatted(date:.omitted,time:.shortened) : plan.date.formatted(date:.abbreviated,time:.shortened))
                if let id = plan.localModel {
                    Label(chat.models.first(where: { $0.id == id })?.name ?? "Modellen mangler",systemImage:"iphone")
                    if !chat.bot.access.reminders { Text("Automatik er sat på pause i rettigheder.") }
                    else if chat.current?.id != id { Text("Venter på den valgte lokale model.") }
                    if let last = plan.lastRun { Text("Senest startet " + last.formatted()).font(.caption) }
                    if let thread = plan.lastThread, chat.bot.threads.contains(where:{ $0.id == thread }) {
                        Button("Se seneste kørsel") {
                            let owner = chat.bot.id
                            if chat.navigate({ try $0.select(owner,thread:thread) }) { leave() }
                        }
                    }
                } else { Label("Påmindelse · manuel start",systemImage:"bell") }
                HStack {
                    Button("Åbn i ny tråd") {
                        if chat.navigate({ $0.addThread() }) { chat.draft = plan.prompt; leave() }
                    }
                    Spacer()
                    Button("Slet",role:.destructive) { removing = plan }
                }
            }
        }.disabled(pending)
        .alert("Slet opgaven fra Planer og stop påmindelsen?",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing = nil}}),presenting:removing) { plan in
            Button("Slet",role:.destructive) {
                let owner = chat.bot.id
                if chat.navigate({ try $0.editBot(owner) { $0.plans?.removeAll { $0.id == plan.id } } }) {
                    LabReminders.remove([plan],owner:owner)
                }
            }
            Button("Annuller",role:.cancel) {}
        }
    }
    private func add() {
        let owner = chat.bot.id
        var plan = LabPlan(prompt:prompt.trimmingCharacters(in:.whitespacesAndNewlines),date:date,daily:daily,localModel:automatic ? chat.current?.id : nil)
        plan.origin = chat.bot.selected
        pending = true
        Task { @MainActor in
            defer { pending = false }
            do {
                let notified = try await LabReminders.schedule(plan,owner:owner)
                guard notified || plan.localModel != nil else {
                    chat.notice = "Tjek tidspunktet og tillad notifikationer i Indstillinger."
                    return
                }
                guard chat.bot.id == owner, chat.navigate({ try $0.editBot(owner) { $0.plans = ($0.plans ?? []) + [plan] } }) else {
                    LabReminders.remove([plan],owner:owner)
                    return
                }
                prompt = ""
                if !notified { chat.notice = "Planen er gemt. Notifikationer er slået fra." }
            } catch { chat.notice = error.localizedDescription }
        }
    }
}
