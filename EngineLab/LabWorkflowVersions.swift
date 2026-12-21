import SwiftUI

struct LabWorkflowVersions: View {
    @AppStorage private var saved: Data
    @State private var draft: [LabTextOperation] = [.trim]
    @State private var input: String
    @State private var baseline: UUID?
    @State private var candidate: UUID?
    @State private var purpose = ""
    @State private var sampleResult: String?
    @State private var manualVersion: UUID?
    @State private var runResult: String?
    @State private var applyFailed = false
    private let useInDraft: ((String) -> Bool)?

    init(owner: UUID, initialText: String? = nil, useInDraft: ((String) -> Bool)? = nil) {
        _saved = AppStorage(wrappedValue: Data(), "lab.workflowVersions.\(owner.uuidString)")
        _input = State(initialValue: initialText ?? "B\nA\nB")
        self.useInDraft = useInDraft
    }
    private var versions: [LabTextWorkflow] {
        (try? JSONDecoder().decode([LabTextWorkflow].self, from: saved)) ?? []
    }
    private var runnable: [LabTextWorkflow] { versions.filter { $0.isManual && !$0.steps.isEmpty } }
    var body: some View {
        List {
            Section("Kør en gemt version") {
                TextField("Tekst til workflowet", text: $input, axis: .vertical)
                if runnable.isEmpty {
                    Text("Gem en version nedenfor, så du kan køre den her.").foregroundStyle(.secondary)
                } else {
                    Picker("Version", selection: $manualVersion) {
                        Text("Vælg version").tag(nil as UUID?)
                        ForEach(Array(versions.enumerated()).filter { $0.element.isManual && !$0.element.steps.isEmpty },
                                id: \.element.id) { index, version in
                            Text(versionTitle(index, version)).tag(Optional(version.id))
                        }
                    }
                    Button("Kør workflow") {
                        runResult = runnable.first { $0.id == manualVersion }?.result(for: input)
                    }.disabled(manualVersion == nil || input.isEmpty)
                }
                if let runResult {
                    Text(runResult.isEmpty ? "Resultatet er tomt." : runResult).textSelection(.enabled)
                    if let useInDraft {
                        Button("Brug i chatkladden") { applyFailed = !useInDraft(runResult) }
                            .disabled(runResult.isEmpty)
                    }
                }
                if applyFailed {
                    Text("Chatkladden er ændret. Kopiér resultatet herfra for at beholde begge tekster.")
                        .foregroundStyle(.secondary)
                }
            }
            Section("Byg en version") {
                TextField("Navn eller formål", text: $purpose, axis: .vertical)
                ForEach(draft.indices, id: \.self) { i in Text("\(i+1). \(draft[i].rawValue)") }
                Menu("Tilføj trin") {
                    ForEach(LabTextOperation.allCases, id: \.self) { op in Button(op.rawValue) { draft.append(op) } }
                }
                Button("Fjern sidste trin") { _ = draft.popLast() }.disabled(draft.isEmpty)
                Button("Gem version") {
                    let version = LabTextWorkflow(steps: draft, purpose: purpose, trigger: .manual)
                    let previous = versions
                    if let data = try? JSONEncoder().encode(previous + [version]) {
                        saved = data
                        baseline = previous.last?.id ?? version.id
                        candidate = version.id
                        manualVersion = version.id
                    }
                }.disabled(draft.isEmpty)
            }
            Section("Prøvekør kladden lokalt") {
                Button("Prøv med teksten ovenfor") {
                    let version = LabTextWorkflow(steps: draft, purpose: purpose, trigger: .manual)
                    sampleResult = version.result(for: input)
                }.disabled(draft.isEmpty)
                if let sampleResult { Text(verbatim: sampleResult).textSelection(.enabled) }
            }
            Section("Sammenlign med samme input") {
                picker("Fra", $baseline)
                picker("Til", $candidate)
                if let a = versions.first(where: { $0.id == baseline }),
                   let b = versions.first(where: { $0.id == candidate }) {
                    if let i = a.divergence(from: b, input: input) {
                        Text("Første forskellige resultat ved trin \(i+1)")
                        Text(a.trace(input).dropFirst(i).first ?? "Trin mangler")
                        Text(b.trace(input).dropFirst(i).first ?? "Trin mangler")
                    } else { Text("Samme resultat ved alle trin") }
                }
            }
            if !versions.isEmpty {
                Section("Gemte versioner") {
                    ForEach(Array(versions.enumerated()), id: \.element.id) { index, version in
                        VStack(alignment: .leading) {
                            Text(versionTitle(index, version))
                            Text("Udløser · \((version.trigger ?? .manual).rawValue)")
                            Text("Handlinger · " + version.steps.map(\.rawValue).joined(separator: " → "))
                                .font(.footnote)
                            if !version.isManual {
                                Text("Ældre version. Gem trinnene som en ny version for at køre dem manuelt.")
                                    .font(.footnote).foregroundStyle(.secondary)
                                Button("Brug trinnene i en ny version") {
                                    draft = version.steps
                                    purpose = version.purpose ?? ""
                                }
                            }
                        }
                    }.onDelete(perform: deleteVersions)
                }
            }
        }.navigationTitle("Tekstworkflows")
        .onAppear {
            baseline = versions.dropLast().last?.id ?? versions.last?.id
            candidate = versions.last?.id
            manualVersion = runnable.last?.id
            if let last = versions.last {
                draft = last.steps
                purpose = last.purpose ?? ""
            }
        }
        .onChange(of: input) { _,_ in sampleResult = nil; clearRun() }
        .onChange(of: draft) { _,_ in sampleResult = nil }
        .onChange(of: manualVersion) { _,_ in clearRun() }
    }

    private func clearRun() {
        runResult = nil
        applyFailed = false
    }

    private func deleteVersions(_ offsets: IndexSet) {
        var remaining = versions
        remaining.remove(atOffsets: offsets)
        guard let data = try? JSONEncoder().encode(remaining) else { return }
        saved = data
        if !remaining.contains(where: { $0.id == manualVersion }) { manualVersion = runnable.last?.id }
        if !remaining.contains(where: { $0.id == baseline }) { baseline = nil }
        if !remaining.contains(where: { $0.id == candidate }) { candidate = nil }
    }

    private func versionTitle(_ index: Int, _ version: LabTextWorkflow) -> String {
        let purpose = version.purpose?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return purpose.isEmpty ? "Version \(index + 1)" : "Version \(index + 1) · \(purpose)"
    }
    private func picker(_ label: String, _ selection: Binding<UUID?>) -> some View {
        Picker(label, selection: selection) {
            Text("Vælg version").tag(nil as UUID?)
            ForEach(Array(versions.enumerated()), id: \.element.id) { index, version in
                Text(versionTitle(index, version)).tag(Optional(version.id))
            }
        }
    }
}
