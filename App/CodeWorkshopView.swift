import SwiftUI
import UniformTypeIdentifiers

@MainActor struct CodeWorkshopView: View {
    @State private var state = CodeWorkshopState()
    @State private var loaded = false
    @State private var error: String?
    @State private var name = ""
    @State private var newProject = false
    @State private var newFile = false
    @State private var importing = false
    @State private var importProject: UUID?
    @State private var draft = ""
    @State private var removeProject = false

    private let root = URL.applicationSupportDirectory.appending(path: "FadedAI", directoryHint: .isDirectory)
    private var store: LocalFileStore { .init(root: root, maximumBytes: 10_000_000) }
    private var location: URL { root.appending(path: "code-workshop.json") }
    private var project: CodeWorkshopProject? { state.activeProject.flatMap { state.project($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.m) {
            FadedDetailText("Lokale projekter på iPhone. Filer åbnes uden at køre kode.")
            if let error { FadedDetailText(error) }
            if loaded {
                controls
                if let project { files(in: project) }
                else { FadedDetailText("Opret et projekt for at komme i gang."); Spacer() }
            } else {
                FadedSecondaryButton("Indlæs igen", icon: "arrow.clockwise") { openStore() }
                Spacer()
            }
        }
        .padding(FadedSpacing.edge)
        .background { FadedBackground(variant: .terminal) }
        .navigationTitle("Projekter på iPhone")
        .navigationBarTitleDisplayMode(.inline)
        .task { if !loaded { openStore() } }
        .alert("Nyt projekt", isPresented: $newProject) {
            TextField("Projektnavn", text: $name)
            Button("Opret") { if change({ try $0.createProject(named: name) }) { syncEditor() } }
            Button("Annuller", role: .cancel) {}
        }
        .alert("Slet projekt og lokale kopier?", isPresented: $removeProject) {
            Button("Slet projekt", role: .destructive) {
                if let project, change({ try $0.removeProject(project.id) }) { syncEditor() }
            }
            Button("Annuller", role: .cancel) {}
        } message: {
            Text("Dine oprindelige filer i Filer ændres ikke.")
        }
        .alert("Ny fil", isPresented: $newFile) {
            TextField("Filnavn, fx index.html", text: $name)
            Button("Opret") {
                if let project, change({ try $0.addFile(named: name, text: "", to: project.id) }) { syncEditor() }
            }
            Button("Annuller", role: .cancel) {}
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { selection in
            defer { importProject = nil }
            do {
                guard let owner = importProject, state.activeProject == owner else {
                    throw CodeWorkshopState.Failure.invalidSelection
                }
                let url = try selection.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let data = try LocalFileStore.readBytes(from: url, maximumBytes: CodeWorkshopState.maxFileBytes)
                guard let text = String(data: data, encoding: .utf8), !text.contains("\0") else {
                    self.error = "Vælg en tekstfil i UTF-8."
                    return
                }
                if change({ try $0.addFile(named: url.lastPathComponent, text: text, to: owner) }) { syncEditor() }
            } catch { self.error = error.localizedDescription }
        }
    }

    private var controls: some View {
        HStack {
            Menu {
                ForEach(state.projects) { project in
                    Button(project.name) {
                        if saveEditor(), change({ try $0.selectProject(project.id) }) { syncEditor() }
                    }
                }
            } label: { Label(project?.name ?? "Vælg projekt", systemImage: "folder") }
            .disabled(state.projects.isEmpty)
            Spacer()
            Button {
                guard saveEditor() else { return }
                name = ""; newProject = true
            } label: { Label("Nyt projekt", systemImage: "plus") }
        }
    }

    private func files(in project: CodeWorkshopProject) -> some View {
        VStack(alignment: .leading, spacing: FadedSpacing.m) {
            HStack {
                Menu {
                    ForEach(project.files) { file in
                        Button(file.name) { select(file.id, in: project.id) }
                    }
                    Divider()
                    Button("Ny fil") { if saveEditor() { name = ""; newFile = true } }
                    Button("Importér tekstfil") {
                        if saveEditor() { importProject = project.id; importing = true }
                    }
                    Button("Slet projekt", role: .destructive) { removeProject = true }
                } label: { Label("Filer", systemImage: "doc.on.doc") }
                Spacer()
                if let file = project.active {
                    Button("Luk fane") {
                        if saveEditor(), change({ try $0.close(file, in: project.id) }) { syncEditor() }
                    }
                }
            }
            if !project.tabs.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(project.tabs, id: \.self) { id in
                            if let file = project.files.first(where: { $0.id == id }) {
                                Button(file.name) { select(id, in: project.id) }
                                    .buttonStyle(.bordered)
                                    .accessibilityAddTraits(id == project.active ? .isSelected : [])
                            }
                        }
                    }
                }
            }
            if let file = project.files.first(where: { $0.id == project.active }) {
                TextEditor(text: $draft)
                    .font(.system(.body, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .accessibilityLabel("Redigér \(file.name)")
                FadedSecondaryButton("Gem fil", icon: "checkmark") { _ = saveEditor() }
                if !draft.utf8.elementsEqual(file.text.utf8) { FadedDetailText("Ikke gemt endnu") }
            } else {
                FadedDetailText("Åbn en fil, eller tilføj en i menuen Filer.")
                Spacer()
            }
        }
    }

    private func select(_ file: UUID, in project: UUID) {
        if saveEditor(), change({ try $0.open(file, in: project) }) { syncEditor() }
    }

    private func openStore() {
        do {
            let saved = try store.read(CodeWorkshopState.self, from: location)
            try saved.validate()
            state = saved
            loaded = true
            error = nil
            syncEditor()
        } catch let failure where LocalFileStore.isMissing(failure) {
            state = .init()
            loaded = true
            error = nil
        } catch { self.error = CodeWorkshopState.Failure.unreadable.localizedDescription }
    }

    private func syncEditor() {
        draft = project.flatMap { project in project.files.first(where: { $0.id == project.active })?.text } ?? ""
    }

    @discardableResult private func saveEditor() -> Bool {
        guard let project, let file = project.files.first(where: { $0.id == project.active }) else { return true }
        guard !draft.utf8.elementsEqual(file.text.utf8) else { return true }
        return change { try $0.edit(draft, file: file.id, in: project.id) }
    }

    private func change(_ update: (inout CodeWorkshopState) throws -> Void) -> Bool {
        guard loaded else { return false }
        do {
            let onDisk: UUID?
            do { onDisk = try store.read(CodeWorkshopState.self, from: location).revision }
            catch let failure where LocalFileStore.isMissing(failure) { onDisk = nil }
            guard onDisk == state.revision else { throw CodeWorkshopState.Failure.versionChanged }
            var next = state
            next.revision = UUID()
            try update(&next)
            try next.validate()
            try store.write(next, to: location)
            state = next
            error = nil
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}