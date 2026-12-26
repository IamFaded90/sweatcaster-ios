import SwiftUI

// Samlet indgang til Muse-funktionerne (konverteret fra Muses eget system).
// Hver række åbner en selvstændig visning; lagene bag dem er additive og
// ændrer ikke eksisterende funktioner. Funktioner, der allerede fandtes i
// appen (hemmelighedsboksen, de levende sider, den lagdelte hukommelse),
// står ikke her — de bor, hvor de altid har boet.

struct ClaudeFunctionsHubView: View {
    var api: LiveAPI? = nil
    @State private var unavailable: [String] = []
    @Environment(\.dynamicTypeSize) private var typeSize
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
                        MusePanel("Berørte filer", icon: "folder") {
                            ForEach(unavailable, id: \.self) { Text($0) }
                        }
                        Button("Prøv igen") { checkStorage() }
                    }
                }
                Section("Din hverdag") {
                    everydayGrid.listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
                Section("Tillid og kontrol") {
                    link("Kontrol af færdigt arbejde", icon: "list.bullet.clipboard", detail: "Gennemgå resultater og beviser") { ClaudeVerificationView() }
                    link("Evner og seneste kontrol", icon: "cpu.fill", detail: "Se hvornår en funktion sidst virkede") { ClaudeCapabilityRegistryView() }
                    link("Samtaleresuméer", icon: "bubble.left.and.bubble.right", detail: "Åbn gemte resuméer") { ClaudeCompactionListView() }
                    link("Delingsregler · kun noter", icon: "lock.shield", detail: "Reglerne styrer endnu ikke afsendelse") { ClaudeSharingRulesView() }
                    link("Personer og relationer", icon: "person.3.fill", detail: "Dine egne noter om personer, med kilde") { ClaudeRelationsView() }
                }.museRowSurface()
                Section("Systemet selv") {
                    link("Beskeder fra din AI", icon: "bell", detail: "Hvad der må meldes uopfordret og hvornår") { ClaudeProactivitySettingsView() }
                    link("Forbedringsforslag", icon: "pencil", detail: "Gennemgå forslag fra registrerede hændelser") { ClaudeImprovementInboxView() }
                    link("Vedligeholdelse", icon: "hammer", detail: "Start en gennemgang eller læs loggen") { ClaudeMaintenanceLogView() }
                    link("Overdragelser", icon: "person.2", detail: "Resultater mellem bots, med beviser") { ClaudeHandoffInboxView() }
                    link("Peg på målet · demo", icon: "desktopcomputer", detail: "Prøv markører på et skærmbillede") { ClaudeGroundingDemoView() }
                }.museRowSurface()
            }.musePageSurface()
            .navigationTitle("Muse-funktioner")
            .onAppear { checkStorage() }
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var everydayGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 10) {
            NavigationLink { ClaudeBriefingView() } label: {
                MuseChoice(title: "Din briefing", icon: "sun.max", height: 75)
            }
            NavigationLink { ClaudePreparedResultsView() } label: {
                MuseChoice(title: "Forberedt til dig", icon: "tray.full", height: 75)
            }
            NavigationLink { ClaudeGoalListView() } label: {
                MuseChoice(title: "Mine mål", icon: "pencil.line", height: 75)
            }
            NavigationLink { ClaudeCheckpointListView(api: api) } label: {
                MuseChoice(title: "Afbrudte opgaver", icon: "iphone", height: 75)
            }
        }.buttonStyle(MusePress())
    }

    private func link<Destination: View>(_ title: String, icon: String, detail: String, @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink {
            destination()
        } label: {
            MuseControlLabel(title: title, icon: icon)
        }.accessibilityHint(detail)
    }
}
