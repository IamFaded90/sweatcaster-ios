import SwiftUI

struct LabWorkflowVersions: View {
    @AppStorage private var saved: Data
    @State private var draft: [LabTextOperation] = [.trim]
    @State private var input = "B\nA\nB"
    @State private var baseline: UUID?
    @State private var candidate: UUID?
    @State private var purpose = ""
    @State private var trigger = LabTextTrigger.manual
    @State private var exampleEvent = LabTextTrigger.manual
    @State private var sampleResult: String?
    init(owner: UUID) {
        _saved = AppStorage(wrappedValue: Data(), "lab.workflowVersions.\(owner.uuidString)")
    }
    private var versions: [LabTextWorkflow] {
        (try? JSONDecoder().decode([LabTextWorkflow].self, from: saved)) ?? []
    }
    var body: some View {
        List {
            Section("Byg en version") {
                TextField("Hvad skal automatiseringen gøre?", text: $purpose, axis: .vertical)
                eventPicker("Udløses af", $trigger)
                ForEach(draft.indices, id: \.self) { i in Text("\(i+1). \(draft[i].rawValue)") }
                Menu("Tilføj trin") {
                    ForEach(LabTextOperation.allCases, id: \.self) { op in Button(op.rawValue) { draft.append(op) } }
                }
                Button("Fjern sidste trin") { _ = draft.popLast() }.disabled(draft.isEmpty)
                Button("Gem version") {
                    let version = LabTextWorkflow(steps: draft, purpose: purpose, trigger: trigger)
                    let previous = versions
                    if let data = try? JSONEncoder().encode(previous + [version]) {
                        saved = data
                        baseline = previous.last?.id ?? version.id
                        candidate = version.id
                    }
                }.disabled(draft.isEmpty)
            }
            Section("Prøvekør kladden lokalt") {
                eventPicker("Eksempelhændelse", $exampleEvent)
                TextField("Eksempeldata", text: $input, axis: .vertical)
                Button("Kør med eksempeldata") {
                    let version = LabTextWorkflow(steps: draft, purpose: purpose, trigger: trigger)
                    sampleResult = version.preview(event: exampleEvent, sample: input)?.last ?? "Hændelsen udløste ingen handling."
                }.disabled(draft.isEmpty)
                if let sampleResult { Text(verbatim: sampleResult).textSelection(.enabled) }
            }
            Section("Sammenlign med samme input") {
                TextField("Prøvetekst", text: $input, axis: .vertical)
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
        }.navigationTitle("Tekstworkflows")
        .onAppear {
            baseline = versions.dropLast().last?.id ?? versions.last?.id
            candidate = versions.last?.id
            if let last = versions.last {
                draft = last.steps
                purpose = last.purpose ?? ""
                trigger = last.trigger ?? .manual
            }
        }
        .onChange(of: input) { _,_ in sampleResult = nil }
        .onChange(of: draft) { _,_ in sampleResult = nil }
        .onChange(of: trigger) { _,_ in sampleResult = nil }
        .onChange(of: exampleEvent) { _,_ in sampleResult = nil }
    }
    private func eventPicker(_ label: String, _ selection: Binding<LabTextTrigger>) -> some View {
        Picker(label, selection: selection) {
            ForEach(LabTextTrigger.allCases, id: \.self) { event in Text(event.rawValue).tag(event) }
        }
    }
    private func picker(_ label: String, _ selection: Binding<UUID?>) -> some View {
        Picker(label, selection: selection) {
            Text("Vælg version").tag(nil as UUID?)
            ForEach(Array(versions.enumerated()), id: \.element.id) { index, version in
                Text("Version \(index+1)").tag(Optional(version.id))
            }
        }
    }
}
