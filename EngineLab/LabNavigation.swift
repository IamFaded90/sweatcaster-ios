import SwiftUI
import AVFoundation

struct LabDrawer: View {
    @ObservedObject var chat: LabChat
    let close: () -> Void
    let home: () -> Void
    let enterThread: () -> Void
    let computer: () -> Void
    let models: () -> Void
    let manage: () -> Void
    let profile: () -> Void
    let work: () -> Void
    let services: () -> Void
    let privateChat: () -> Void
    let downloads: () -> Void
    let tests: () -> Void
    @State private var search = ""
    @State private var archive = false
    @State private var project: String?
    @State private var assigning: LabThread?
    @State private var projectTitle = ""
    @State private var deletingProject = false
    @State private var library = false
    private var projects: [String] {
        Set(chat.bot.threads.compactMap(\.projectName)).sorted()
    }
    private var matching: [LabThread] {
        let matches = Set(chat.ownerRows.filter { !search.isEmpty && ($0.goal.localizedCaseInsensitiveContains(search) || $0.answer.localizedCaseInsensitiveContains(search)) }.map { $0.conversationID ?? LabDirectory.originalThread })
        return chat.bot.threads.filter {
            ($0.archived ?? false) == archive && (project == nil || $0.projectName == project) && (search.isEmpty || chat.title($0).localizedCaseInsensitiveContains(search) || matches.contains($0.id))
        }.sorted { $0.pinned == true && $1.pinned != true }
    }
    @State private var rename: LabThread?
    @State private var title = ""
    @State private var removing: LabThread?
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                LabCompanion(look: chat.bot.look, mood: .idle, animate: false, appearance: chat.bot.appearance, variant: chat.bot.mascotID)
                    .scaleEffect(0.73)
                    .frame(width: 50, height: 50)
                    .clipShape(Circle())
                Text(chat.bot.name).font(.title2.bold()).lineLimit(2)
                Spacer()
                Button("Luk",systemImage:"xmark",action:close).labelStyle(.iconOnly).frame(width:44,height:44)
            }
            ScrollView {
            VStack(alignment:.leading,spacing:4) {
            Group {
                Button("Hjem", systemImage:"house",action:home)
                Button("Samtale", systemImage:"bubble.left",action:enterThread)
                Button("Bottens computer",systemImage:"desktopcomputer",action:computer)
                Button("Privat chat",systemImage:"lock.bubble",action:privateChat)
                Button("Mine bots",systemImage:"person.2",action:manage)
                Button("Arbejde",systemImage:"tray.full",action:work)
                Button("Botprofil og aktivitet",systemImage:"person.crop.circle",action:profile)
                Button("Plugins og forbindelser",systemImage:"puzzlepiece.extension",action:services)
                Button("Bibliotek · hent modeller",systemImage:"books.vertical",action:downloads)
                Button("Indstillinger · udseende og modeller",systemImage:"slider.horizontal.3",action:models)
                Button("Testcenter",systemImage:"stethoscope",action:tests)
                Button("Ny tråd",systemImage:"square.and.pencil") {
                    if chat.navigate({ $0.addThread() }) { enterThread() }
                }
            }.frame(minHeight:40).disabled(chat.busy)
            Divider()
            HStack {
                Text(archive ? "Arkiv" : "Tråde · \(chat.bot.name)").font(.headline).lineLimit(2)
                Spacer()
                Button(archive ? "Tilbage" : "Arkiv") { archive.toggle() }
            }
            if !projects.isEmpty {
                HStack {
                    Menu {
                        Button("Alle projekter") { project = nil }
                        ForEach(projects, id: \.self) { name in
                            Button(name) { project = name }
                        }
                        if project != nil {
                            Button("Opløs projekt", role: .destructive) { deletingProject = true }
                        }
                    } label: { Label(project ?? "Alle projekter", systemImage: "folder").lineLimit(1) }
                    Spacer()
                    if chat.bot.thread.projectName != nil {
                        Button("Videnssamling", systemImage: "books.vertical") { library = true }
                            .labelStyle(.iconOnly).frame(width:44,height:44)
                    }
                }.disabled(chat.busy)
            }
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Søg i denne bots tråde", text:$search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button("Ryd søgning", systemImage: "xmark.circle.fill") { search = "" }.labelStyle(.iconOnly)
                }
            }.padding(.horizontal, 12).frame(minHeight: 44).labGlass(in: Capsule())
            if chat.busy { Text("Vent, eller stop svaret før du skifter tråd.").font(.footnote) }
                LazyVStack(spacing:6) {
                    ForEach(matching) { thread in
                        HStack(spacing:4) {
                            if thread.pinned == true { Image(systemName:"pin.fill").font(.caption) }
                            Button {
                                if chat.navigate({ try $0.select(chat.bot.id,thread:thread.id) }) { enterThread() }
                            } label: {
                                Text(chat.title(thread)).lineLimit(2).frame(maxWidth:.infinity,minHeight:44,alignment:.leading).contentShape(Rectangle())
                            }
                            Menu {
                                Button(thread.pinned == true ? "Frigør" : "Fastgør",systemImage:"pin") {
                                    chat.navigate { try $0.editThread(thread.id) { $0.pinned = thread.pinned != true } }
                                }
                                Button(archive ? "Flyt til tråde" : "Arkivér",systemImage:"archivebox") {
                                    chat.navigate { try $0.editThread(thread.id) { $0.archived = !archive } }
                                }
                                Menu("Projekt", systemImage: "folder") {
                                    Button("Nyt projekt") { projectTitle = ""; assigning = thread }
                                    ForEach(projects, id: \.self) { name in
                                        Button(name) { assign(name, to: thread) }
                                    }
                                    if thread.projectName != nil {
                                        Button("Fjern fra projekt") { assign(nil, to: thread) }
                                    }
                                }
                                Button("Omdøb",systemImage:"pencil") { title = chat.title(thread); rename = thread }
                                Button("Slet tråd",systemImage:"trash",role:.destructive) { removing = thread }
                            } label: { Image(systemName:"ellipsis").frame(width:44,height:44) }
                                .accessibilityLabel("Administrer \(chat.title(thread))")
                        }.padding(.leading,12).padding(.vertical,2)
                            .background(chat.bot.selected == thread.id ? Color.white.opacity(0.14) : Color.clear,in:RoundedRectangle(cornerRadius:15))
                            .accessibilityAddTraits(chat.bot.selected == thread.id ? .isSelected : [])
                    }
                }.disabled(chat.busy)
            }
            }
        }.padding(18).foregroundStyle(.white)
        .background(LabPalette.dusk.ignoresSafeArea())
        .onChange(of: projects) { _, names in
            if let project, !names.contains(project) { self.project = nil }
        }
        .onChange(of: chat.bot.id) { _, _ in
            project = nil; assigning = nil; deletingProject = false; library = false
        }
        .sheet(isPresented: $library) {
            LabProjectLibrary(chat: chat, owner: chat.bot.id, thread: chat.bot.selected, open: {
                library = false
                enterThread()
            })
        }
        .alert("Nyt projekt", isPresented: Binding(get:{ assigning != nil },set:{ if !$0 { assigning = nil } }), presenting: assigning) { thread in
            TextField("Projektnavn", text: $projectTitle)
            Button("Gem") { assign(projectTitle, to: thread) }
                .disabled(!(1...48).contains(projectTitle.trimmingCharacters(in: .whitespacesAndNewlines).count))
            Button("Annuller", role:.cancel) {}
        }
        .alert("Opløs projekt?", isPresented: $deletingProject) {
            Button("Opløs", role:.destructive) {
                if let project, chat.navigate({ try $0.removeProject(project, owner: chat.bot.id) }) { self.project = nil }
            }
            Button("Annuller", role:.cancel) {}
        } message: { Text("Fjerner grupperingen. Tråde og deres bilag bevares.") }
        .alert("Omdøb tråd",isPresented:Binding(get:{rename != nil},set:{if !$0 {rename = nil}})) {
            TextField("Navn",text:$title)
            Button("Gem") { if let rename { chat.navigate { try $0.rename(rename.id,title:title) } } }
            Button("Annuller",role:.cancel) {}
        }
        .alert("Slet tråd?",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing = nil}}),presenting:removing) { thread in
            Button("Slet",role:.destructive) { chat.purge(owner:chat.bot.id,thread:thread.id) }
            Button("Annuller",role:.cancel) {}
        } message: { thread in
            Text("Fjerner »\(chat.title(thread))« med beskeder, lokale bilag, resultater og tilknyttede minder. Andre tråde og originaler i Filer bevares.")
        }
    }
    private func assign(_ name: String?, to thread: LabThread) {
        if chat.navigate({ try $0.project(name, thread: thread.id, owner: chat.bot.id) }) {
            project = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

private struct LabProjectLibrary: View {
    @ObservedObject var chat: LabChat
    let owner: UUID
    let thread: UUID
    let open: () -> Void
    @Environment(\.dismiss) private var dismiss
    private struct Entry: Identifiable {
        let id: UUID
        let source: String
        let text: String
    }
    private var entries: [Entry] {
        guard chat.bot.id == owner, chat.bot.selected == thread,
              let name = chat.bot.thread.projectName else { return [] }
        let ids = Set(chat.bot.threads.filter { $0.projectName == name && $0.archived != true }.map(\.id))
        var seen = Set<UUID>()
        var items: [Entry] = []
        for record in chat.ownerRows where record.owner == owner && record.state == .completed &&
            record.isSharedExcerpt != true && ids.contains(record.conversationID ?? LabDirectory.originalThread) {
            for file in record.readSharedFiles where seen.insert(file.id).inserted {
                items.append(Entry(id: file.id, source: record.goal, text: file.text))
            }
        }
        return items
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Viser fuldt læste tekstbilag fra aktive tråde i den åbne tråds projekt. Vælg et bilag til én besked.")
                    if entries.isEmpty { Text("Ingen læste bilag i projektet.").foregroundStyle(.secondary) }
                } header: { Text(chat.bot.thread.projectName ?? "Videnssamling") }
                ForEach(entries) { file in
                    DisclosureGroup {
                        Text(file.text).privacySensitive()
                        Button("Vedhæft til næste besked") {
                            guard !chat.busy, chat.attachment == nil, chat.revise == nil, !chat.web,
                                  chat.connection == nil, chat.mailRequest == nil,
                                  entries.contains(where: { $0.id == file.id && $0.text == file.text }) else { return }
                            chat.attachment = file.text
                            open()
                        }.disabled(chat.busy || chat.attachment != nil || chat.revise != nil || chat.web ||
                            chat.connection != nil || chat.mailRequest != nil)
                    } label: { Label(file.source, systemImage: "doc.text").lineLimit(2) }
                }
            }
            .navigationTitle("Videnssamling")
            .toolbar { Button("Luk") { dismiss() } }
        }
    }
}

struct LabBots: View {
    @ObservedObject var chat: LabChat
    @Environment(\.dismiss) private var dismiss
    @State private var editor = false
    @State private var editing: LabBot?
    @State private var removing: LabBot?
    @State private var name = ""
    @State private var role = ""
    @State private var look = LabLook.iris
    @State private var appearance: LabHumanStyle?
    @State private var variant = "youngYN"
    @State private var voice = ""
    var editCurrent = false
    private func edit(_ bot: LabBot?) {
        editing = bot
        appearance = bot?.appearance
        variant = bot?.mascotID ?? "youngYN"
        voice = bot?.voice ?? ""
        name = bot?.name ?? ""
        role = bot?.role ?? ""
        look = bot?.look ?? LabLook.allCases[chat.directory.bots.count % LabLook.allCases.count]
        editor = true
    }
    var body: some View {
        NavigationStack {
            List {
                Button("Opret bot",systemImage:"plus") { edit(nil) }
                ForEach(chat.directory.bots) { bot in
                    HStack {
                        Button {
                            if chat.navigate({ try $0.select(bot.id) }) { dismiss() }
                        } label: {
                            HStack {
                                LabCompanion(look:bot.look,mood:.idle,animate:false,appearance:bot.appearance,variant:bot.mascotID)
                                    .scaleEffect(0.7).frame(width:50,height:50).clipShape(Circle())
                                VStack(alignment:.leading) {
                                    Text(bot.name).font(.headline)
                                    if !bot.role.isEmpty { Text(bot.role).lineLimit(2) }
                                    Text("\(bot.threads.count) tråd\(bot.threads.count == 1 ? "" : "e") · \(String(bot.id.uuidString.prefix(6)))")
                                }.font(.caption)
                                Spacer()
                                if bot.id == chat.bot.id { Image(systemName:"checkmark").accessibilityLabel("Valgt") }
                            }
                        }.buttonStyle(.plain)
                        Menu {
                            Button("Rediger",systemImage:"pencil") { edit(bot) }
                            Button("Slet bot",systemImage:"trash",role:.destructive) { removing = bot }
                        } label: { Image(systemName:"ellipsis").frame(width:44,height:44) }
                            .accessibilityLabel("Administrer \(bot.name)")
                    }
                }
            }.navigationTitle("Mine bots")
            .scrollContentBackground(.hidden).background(LabPalette.dusk.ignoresSafeArea())
            .onAppear { if editCurrent && editing == nil { edit(chat.bot) } }
            .onChange(of:editor) { _,open in if editCurrent && !open { dismiss() } }
            .toolbar { Button("Luk") { dismiss() } }
            .navigationDestination(isPresented:$editor) {
                Form {
                    Section("Profil") {
                        TextField("Navn",text:$name)
                        TextField("Rolle og skrivestil",text:$role,axis:.vertical).lineLimit(2...6)
                    }
                    Section("Figur i chatten") {
                        HStack(spacing: 14) {
                            LabCompanion(look:look,mood:.idle,appearance:appearance,variant:variant,motion:editing?.motionLevel ?? 0.7)
                                .clipShape(Circle())
                            Picker("Figur", selection: Binding(get: { MuseLook.matches(variant) ? "standard" : variant }, set: { variant = $0 })) {
                                Text("Young YN").tag("youngYN")
                                Text("Muse · Sort").tag("standard")
                                Text("Klassisk").tag("classic")
                                if !MuseLook.matches(variant) && !["youngYN","classic"].contains(variant) {
                                    Text("Fra Karakterstudie").tag(variant)
                                }
                            }.labelsHidden()
                        }
                        Text("Du finder flere figurer og reaktioner i Botprofil → Karakterstudie.").font(.footnote)
                    }
                    if variant == "classic" {
                    Section("Klassisk portræt") {
                        ForEach(LabLook.allCases,id:\.self) { style in
                            Button { look = style } label: {
                                HStack {
                                    LabCompanion(look:style,mood:.idle,animate:style == look,appearance:appearance,
                                                 motion:editing?.motionLevel ?? 0.7)
                                    Text(style.rawValue)
                                    Spacer()
                                    if style == look { Image(systemName:"checkmark") }
                                }
                            }
                        }
                    }
                    LabHumanEditor(look:look,appearance:$appearance,motion:editing?.motionLevel ?? 0.7)
                    }
                    Section("Oplæsning") {
                        if let id = editing?.id, let bot = chat.directory.bots.first(where:{ $0.id == id }) {
                            NavigationLink { LabVoiceStudio(chat:chat,bot:bot) } label: {
                                LabeledContent("Stemmestudie",value:bot.speech.choice.name)
                            }
                        } else {
                            Picker("Apple-stemme",selection:$voice) {
                                Text("Dansk · standard").tag("")
                                ForEach(AVSpeechSynthesisVoice.speechVoices().filter { ["da-DK","en-US"].contains($0.language) },id:\.identifier) { v in
                                    Text(v.name + " · " + v.language).tag(v.identifier)
                                }
                            }
                            Text("Efter oprettelse kan du vælge egne stemmer i botprofilens Stemmestudie.").font(.footnote)
                        }
                    }
                    Button("Gem") {
                        if chat.navigate({ roster in
                            try roster.profile(editing?.id,name:name,role:role,look:look)
                            let id = editing?.id ?? roster.active
                            try roster.editBot(id) { bot in
                                bot.appearance = appearance
                                bot.mascot = variant
                                if editing == nil, !voice.isEmpty, let selected = AVSpeechSynthesisVoice(identifier:voice) {
                                    bot.setSpeech(.init(choice:.init(kind:.system,id:voice,name:selected.name),
                                                        language:selected.language))
                                }
                            }
                        }) { dismiss() }
                    }.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || name.count > 40 || role.count > 400)
                    Text("Navn op til 40 tegn. Rolle op til 400 tegn. Hver bot har sine egne tråde og gemte minder. Modelfiler deles på telefonen.").font(.footnote)
                }.navigationTitle(editing == nil ? "Ny bot" : "Rediger bot")
                .scrollContentBackground(.hidden).background(LabPalette.dusk.ignoresSafeArea())
            }
            .alert("Slet bot?",isPresented:Binding(get:{removing != nil},set:{if !$0 {removing = nil}}),presenting:removing) { bot in
                Button("Slet",role:.destructive) { chat.purge(owner:bot.id,thread:nil) }
                Button("Annuller",role:.cancel) {}
            } message: { bot in
                Text("Fjerner \(bot.name) (\(String(bot.id.uuidString.prefix(6)))) med profil, egne stemmer, lydklip, metoder, påmindelser, lokale adgange og nøgler, tråde, kø, bilag, resultater og minder. Andre bots, modeller, originaler og konti hos udbyderne bevares.")
            }
        }
    }
}
