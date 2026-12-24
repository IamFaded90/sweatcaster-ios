import SwiftUI

// Samlet indgang til Muse-funktionerne (konverteret fra Muses eget system).
// Hver række åbner en selvstændig visning; lagene bag dem er additive og
// ændrer ikke eksisterende funktioner. Funktioner, der allerede fandtes i
// appen (hemmelighedsboksen, de levende sider, den lagdelte hukommelse),
// står ikke her — de bor, hvor de altid har boet.

struct ClaudeFunctionsHubView: View {
    var api: LiveAPI? = nil
    @State private var unavailable: [String] = []
    private func checkStorage() {
        var files: [String] = []
        if ClaudeFileStore<ClaudeReactionBook>(fileName: "reactions.json").unreadable { files.append("reactions.json") }
        if ClaudeFileStore<ClaudeCompactionBook>(fileName: "compactions.json").unreadable { files.append("compactions.json") }
        if ClaudeFileStore<ClaudeCheckpointBook>(fileName: "checkpoints.json").unreadable { files.append("checkpoints.json") }
        if ClaudeFileStore<ClaudeHandoffBook>(fileName: "handoffs.json").unreadable { files.append("handoffs.json") }
        if ClaudeFileStore<ClaudeGoalBook>(fileName: "tracked-goals.json").unreadable { files.append("tracked-goals.json") }
        if ClaudeFileStore<ClaudeProposalBook>(fileName: "improvement-proposals.json").unreadable { files.append("improvement-proposals.json") }
        if ClaudeFileStore<ClaudeMaintenanceBook>(fileName: "maintenance-log.json").unreadable { files.append("maintenance-log.json") }
        if ClaudeFileStore<ClaudeProactivitySettings>(fileName: "proactivity.json").unreadable { files.append("proactivity.json") }
        if ClaudeFileStore<ClaudePreparedBook>(fileName: "prepared-results.json").unreadable { files.append("prepared-results.json") }
        if ClaudeFileStore<ClaudeCapabilityBook>(fileName: "capability-registry.json").unreadable { files.append("capability-registry.json") }
        if ClaudeFileStore<ClaudeSharingBook>(fileName: "sharing-rules.json").unreadable { files.append("sharing-rules.json") }
        if ClaudeFileStore<ClaudeRelationsBook>(fileName: "contact-notes.json").unreadable { files.append("contact-notes.json") }
        if ClaudeFileStore<ClaudeDeliveryLog>(fileName: "delivery-log.json").unreadable { files.append("delivery-log.json") }
        if ClaudeFileStore<ClaudeDraftBook>(fileName: "drafts.json").unreadable { files.append("drafts.json") }
        if ClaudeFileStore<ClaudeProvenanceBook>(fileName: "memory-provenance.json").unreadable { files.append("memory-provenance.json") }
        if ClaudeFileStore<ClaudeVerificationBook>(fileName: "verifications.json").unreadable { files.append("verifications.json") }
        unavailable = files
    }
    var body: some View {
        NavigationStack {
            List {
                if !unavailable.isEmpty {
                    Section("Nogle oplysninger kunne ikke læses") {
                        Text("En tom liste kan skyldes en læsefejl. De berørte filer er beskyttet mod overskrivning.")
                        DisclosureGroup("Berørte filer") {
                            ForEach(unavailable, id: \.self) { Text($0) }
                        }
                        Button("Prøv igen") { checkStorage() }
                    }
                }
                Section("Din hverdag") {
                    link("Din briefing", icon: "newspaper", detail: "Nyt fra dine egne data, vist én gang") { ClaudeBriefingView() }
                    link("Forberedt til dig", icon: "tray.full", detail: "Færdige resultater, der venter på dit ja") { ClaudePreparedResultsView() }
                    link("Mål og forpligtelser", icon: "target", detail: "Mål med fremdrift og bevis") { ClaudeGoalListView() }
                    link("Fortsæt hvor du slap", icon: "arrow.counterclockwise.circle", detail: "Afbrudte opgaver med delresultater") { ClaudeCheckpointListView(api: api) }
                }.museRowSurface()
                Section("Tillid og kontrol") {
                    link("Kontrol af færdigt arbejde", icon: "checkmark.seal", detail: "Intet er færdigt, før det er kontrolleret") { ClaudeVerificationView() }
                    link("Evne-register", icon: "list.bullet.clipboard", detail: "Hvornår evner sidst lykkedes i virkeligheden") { ClaudeCapabilityRegistryView() }
                    link("Samtaleresumeer", icon: "doc.text.magnifyingglass", detail: "Hvad der er bevaret fra lange samtaler") { ClaudeCompactionListView() }
                    link("Delingsregler", icon: "person.badge.key", detail: "Hvad der må deles med hvem — og hvad der aldrig må") { ClaudeSharingRulesView() }
                    link("Personer og relationer", icon: "person.2", detail: "Dine egne noter om personer, med kilde") { ClaudeRelationsView() }
                }.museRowSurface()
                Section("Systemet selv") {
                    link("Proaktivitet", icon: "bell.badge", detail: "Hvad der må meldes uopfordret — og hvornår") { ClaudeProactivitySettingsView() }
                    link("Forbedringsforslag", icon: "lightbulb", detail: "Forslag fra virkelige hændelser, klar til dit ja/nej") { ClaudeImprovementInboxView() }
                    link("Vedligeholdelse", icon: "wrench.and.screwdriver", detail: "Log over systemets egne gennemgange") { ClaudeMaintenanceLogView() }
                    link("Overdragelser", icon: "arrow.left.arrow.right", detail: "Resultater mellem bots, med beviser") { ClaudeHandoffInboxView() }
                    link("Peg på målet", icon: "scope", detail: "Markører på skærmbilleder til fjernstyring") { ClaudeGroundingDemoView() }
                }.museRowSurface()
                Section("Om lagene") {
                    Text("Disse funktioner er bygget som nye lag oven på det, appen allerede kan. De ændrer ikke eksisterende data. Hvor en del kræver arbejde på PC’en eller i baggrunden, står det ærligt i funktionsbeskrivelsen — det, du ser her, er delen på telefonen.")
                        .font(.caption).foregroundStyle(.secondary)
                }.museRowSurface()
            }.musePageSurface()
            .navigationTitle("Muse-funktioner")
            .onAppear { checkStorage() }
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func link<Destination: View>(_ title: String, icon: String, detail: String, @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
