import SwiftUI
import PhoneAgentCore

// Keep the sheet open when resuming requires two different permissions.
// Each pending tool is paired with its own destination, even for long inputs.
struct LabRunConsent: View {
    @ObservedObject var chat:LabChat
    var body:some View {
        if let review = chat.readReview {
            NavigationStack {
                List {
                    Section("Opgave") {
                        Text(verbatim:review.task.goal)
                        if review.task.executing {
                            Label("Et afbrudt opslag uden bekræftelse kan blive udført igen.",systemImage:"exclamationmark.triangle")
                        }
                        Text("Bekræftede opslag gentages ikke.").font(.footnote)
                    }
                    ForEach(review.request.missing(review.task),id:\.alias) { step in
                        Section {
                            Text(verbatim:review.grant.parts.first { $0.id == step.account && $0.tool == step.tool }?.label ?? step.tool.name)
                                .font(.headline)
                            Text(verbatim:step.arguments).font(.system(.footnote,design:.monospaced)).textSelection(.enabled)
                        }
                    }
                    Button("Godkend resterende opslag") { chat.continueReads(review) }
                        .buttonStyle(.borderedProminent)
                }
                .navigationTitle("Fortsæt opslag")
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Annuller") { chat.readReview = nil } } }
            }
        } else if let request = chat.cloudRequest {
            LabCloudConsent(chat:chat,request:request)
        }
    }
}

struct LabCloudConsent: View {
    @ObservedObject var chat:LabChat
    let request:LabCloudRequest
    var body:some View {
        NavigationStack {
            List {
                Section("Model og deling") {
                    Text(verbatim:request.run.consentText)
                    if let grant = request.restored ?? (request.resuming == nil ? request.grant : nil) {
                        Label("Også svar fra " + grant.label,systemImage:"link")
                    }
                    if let file = request.source, request.resuming == nil {
                        DisclosureGroup("Bilag · \(file.count) tegn") { Text(verbatim:file) }
                    }
                    if let original = request.resuming ?? request.editing {
                        DisclosureGroup("Tidligere opgave") {
                            Text(verbatim:original.goal)
                            if !original.answer.isEmpty { Text(verbatim:original.answer) }
                            ForEach(original.receipts) { receipt in
                                Text(verbatim:receipt.tool).font(.headline)
                                Text(verbatim:receipt.output).font(.footnote)
                            }
                        }
                        Text("Opgavens tidligere trin, kilder og rettelser kan indgå i kaldet.")
                    }
                    if request.web && request.resuming == nil {
                        Text("Web er valgt. Søgeord og offentlige links kan blive sendt til søgetjenesten.").font(.footnote)
                    }
                    Text("Andre samtaler og private minder medsendes ikke.").font(.footnote)
                }
                Section("Opgave") { Text(verbatim:request.resuming?.goal ?? request.goal) }
                Button("Godkend denne kørsel") { chat.confirmCloud(request) }
                    .buttonStyle(.borderedProminent)
                if !request.options.isEmpty {
                    Section("Vælg et værktøj først") {
                        Text("Del kun beskeden og disse værktøjsnavne med \(request.run.label). Du vælger bagefter, om tjenesten må bruges.").font(.footnote)
                        DisclosureGroup("Se \(request.options.count) navne") {
                            ForEach(request.options) { row in Text(verbatim:row.title) }
                        }
                        Button("Del til værktøjsforslag") { chat.suggestInCloud(request) }
                    }
                }
            }
            .navigationTitle("Del med Cloud?")
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Annuller") { chat.cloudRequest = nil } } }
        }
    }
}

struct LabAccessPanel: View {
    @ObservedObject var chat:LabChat
    private func setting(_ key:WritableKeyPath<LabBotPermissions,Bool>) -> Binding<Bool> {
        Binding(get:{ chat.bot.access[keyPath:key] },set:{ value in
            let owner = chat.bot.id
            chat.navigate { directory in
                try directory.editBot(owner) { bot in
                    var next = bot.access
                    next[keyPath:key] = value
                    bot.permissions = next
                }
            }
        })
    }
    var body:some View {
        Form {
            Section("Muligheder for \(chat.bot.name)") {
                Toggle("Webopslag",isOn:setting(\.web))
                Toggle("Forbindelser og MCP",isOn:setting(\.services))
                Toggle("Find selv værktøjer på iPhone",isOn:Binding(get:{chat.bot.access.suggestTools ?? true},set:{ value in
                    let owner = chat.bot.id
                    chat.navigate { directory in
                        try directory.editBot(owner) { bot in
                            var access = bot.access
                            access.suggestTools = value
                            bot.permissions = access
                        }
                    }
                })).disabled(!chat.bot.access.services)
                Text("En lokal model kan foreslå en forbindelse, når du trykker Send. Du godkender kontoen og opslaget først.").font(.footnote)
                Toggle("Cloudmodeller",isOn:setting(\.cloud))
                Toggle("Del og modtag uddrag",isOn:setting(\.handoff))
                Toggle("Planlagt lokal kørsel",isOn:setting(\.reminders))
            }
            Text("Du bekræfter stadig den konkrete adgang i chatten. Når du slår en mulighed fra, bevares dine konti og tidligere opgaver. Planer kan stadig give en lokal påmindelse.")
        }.navigationTitle("Rettigheder").disabled(chat.busy)
    }
}

struct LabResultSheet: Identifiable {
    let task:AgentRecord
    let learning:Bool
    let id = UUID()
}

struct LabResultReview: View {
    @ObservedObject var chat:LabChat
    let source:LabResultSheet
    @Environment(\.dismiss) private var dismiss
    @State private var excerpt = ""
    @State private var question = "Kontrollér konklusionen i uddraget. Hvad mangler der belæg for?"
    @State private var recipient:UUID?
    @State private var method = LabSkill()
    private var others:[LabBot] { chat.directory.bots.filter { $0.id != source.task.owner && $0.access.handoff } }
    var body:some View {
        NavigationStack {
            Form {
                if source.learning {
                    Section("Metode fra bekræftede trin") {
                        TextField("Navn",text:$method.name)
                        TextField("Fremgangsmåde",text:$method.instructions,axis:.vertical).lineLimit(4...12)
                        Text("Kun fremgangsmåden gemmes. Gennemgå den, og aktivér den senere under Skills.").font(.footnote)
                    }
                    Button("Gem som inaktiv metode") {
                        let owner = chat.bot.id
                        method.name = method.name.trimmingCharacters(in:.whitespacesAndNewlines)
                        method.enabled = false
                        guard chat.rows.contains(source.task), !LabSkill.containsSecret(method.markdown) else {
                            chat.notice = "Tjek opgaven og fjern eventuelle nøgler."
                            return
                        }
                        if chat.navigate({ directory in
                            try directory.editBot(owner) { bot in
                                let methods = bot.skills ?? []
                                guard !methods.contains(where:{ $0.name.caseInsensitiveCompare(method.name) == .orderedSame || $0.instructions == method.instructions }) else {
                                    throw PhoneAgentError.invalid("Der findes allerede en metode med det navn eller indhold. Åbn Skills for at rette den.")
                                }
                                bot.skills = methods + [method]
                            }
                        }) { dismiss() }
                    }.disabled(method.name.isEmpty || method.instructions.isEmpty)
                } else {
                    if others.isEmpty {
                        Text("Opret en anden bot i sidemenuen, eller tillad overdragelse i dens profil.")
                    } else {
                        Picker("Modtager",selection:$recipient) {
                            Text("Vælg bot").tag(nil as UUID?)
                            ForEach(others) { bot in
                                Text(bot.name + " · " + String(bot.id.uuidString.prefix(6))).tag(Optional(bot.id))
                            }
                        }
                    }
                    Section("Kun disse to felter deles") {
                        TextField("Spørgsmål",text:$question,axis:.vertical)
                        TextField("Uddrag",text:$excerpt,axis:.vertical).lineLimit(4...15)
                        Text("Behold kun ét sammenhængende uddrag. En kopi lægges i en ny tråd hos modtageren. Bilag, minder og adgange følger ikke med. Slet kopien hos modtageren, hvis du vil fjerne den.").font(.footnote)
                    }
                    Button("Godkend og åbn hos modtager") {
                        if let recipient, chat.share(source.task,to:recipient,excerpt:excerpt,question:question) { dismiss() }
                    }.disabled(recipient == nil || excerpt.isEmpty || question.isEmpty)
                }
            }
            .navigationTitle(source.learning ? "Lær metode" : "Del med en bot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Annuller") { dismiss() } } }
            .onAppear {
                excerpt = String(source.task.answer.prefix(4000))
                method = LabSkill.learned(from:source.task) ?? LabSkill()
            }
            .alert("Gennemgå valget",isPresented:Binding(get:{ !chat.notice.isEmpty },set:{ if !$0 { chat.notice = "" } })) {
                Button("OK") { chat.notice = "" }
            } message: { Text(chat.notice) }
        }
    }
}

struct LabHandoffCard: View {
    @ObservedObject var chat:LabChat
    let packet:LabHandoff
    @State private var deleting = false
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Label("Godkendt uddrag",systemImage:"person.2").font(.headline)
            Text(verbatim:packet.question)
            DisclosureGroup("Læs uddraget") { Text(verbatim:packet.excerpt).textSelection(.enabled) }
            if chat.rows.isEmpty {
                Button("Gennemgå lokalt på iPhone") { chat.reviewHandoff() }
                    .buttonStyle(.borderedProminent).disabled(chat.busy || !chat.bot.access.handoff)
                Text("Kræver en lokal model. Ingen opslag eller cloud.").font(.footnote)
            }
            Button("Fjern uddrag fra trådens top",role:.destructive) { deleting = true }.disabled(chat.busy)
        }.padding().background(.thinMaterial,in:RoundedRectangle(cornerRadius:20))
        .alert("Fjern uddrag?",isPresented:$deleting) {
            Button("Fjern",role:.destructive) {
                let id = chat.bot.selected
                chat.navigate { try $0.editThread(id) { $0.handoff = nil } }
            }
            Button("Annuller",role:.cancel) {}
        } message:{ Text("Gennemførte opgaver bevares. Slet hele tråden for også at fjerne dens opgaver.") }
    }
}
