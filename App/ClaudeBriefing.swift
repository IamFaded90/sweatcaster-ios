import Foundation
import SwiftUI

// Fn 19: Personlig briefing — en rolig strøm af korte indlæg fra brugerens
// egne data, ikke udefrakommende nyheder.
//
// AgentTodayOverview findes allerede som dagens overblik (kalender m.m.).
// Briefingen her samler det tværgående: forberedte resultater, forslag,
// overdragelser, mål og vedligeholdelse — kun virkelige poster fra de
// respektive lag, og kun det, der ikke allerede er leveret (Fn 22).

struct ClaudeBriefingItem: Identifiable, Equatable {
    var id: String
    var title: String
    var body: String
    var date: Date
    var kind: String
    /// Nøgle til leveringsloggen, så samme indlæg ikke vises to gange.
    var deliveryKey: String { kind + "|" + title + "|" + body }
}

enum ClaudeBriefingComposer {
    /// Samler indlæg fra de lag, der findes. Tomme lag giver ingen indlæg —
    /// der opfindes intet for at fylde strømmen.
    static func compose(
        prepared: ClaudePreparedBook = ClaudePreparedStore.load(),
        proposals: ClaudeProposalBook = ClaudeProposalStore.load(),
        handoffs: ClaudeHandoffBook = ClaudeHandoffStore.load(),
        goals: ClaudeGoalBook = ClaudeGoalStore.load(),
        maintenance: ClaudeMaintenanceBook = ClaudeMaintenanceStore.load()
    ) -> [ClaudeBriefingItem] {
        var items: [ClaudeBriefingItem] = []
        for result in prepared.waiting {
            items.append(.init(
                id: "prepared-\(result.id.uuidString)", title: result.title, body: result.body,
                date: result.createdAt, kind: "Forberedt"))
        }
        for proposal in proposals.waiting {
            items.append(.init(
                id: "proposal-\(proposal.id.uuidString)", title: proposal.title, body: proposal.detail,
                date: proposal.createdAt, kind: "Forslag"))
        }
        for handoff in handoffs.waiting {
            items.append(.init(
                id: "handoff-\(handoff.id.uuidString)", title: handoff.title,
                body: "\(handoff.fromBot) har afleveret et resultat til \(handoff.toBot). Det venter på at blive taget imod.",
                date: handoff.createdAt, kind: "Overdragelse"))
        }
        for goal in goals.active where !goal.progress.isEmpty {
            let latest = goal.progress.sorted { $0.date > $1.date }.first
            if let latest {
                items.append(.init(
                    id: "goal-\(goal.id.uuidString)-\(latest.id.uuidString)", title: goal.title,
                    body: "Seneste fremdrift: \(latest.text)", date: latest.date, kind: "Mål"))
            }
        }
        if let run = maintenance.runs.sorted(by: { $0.ranAt > $1.ranAt }).first {
            items.append(.init(
                id: "maintenance-\(run.id.uuidString)", title: "Vedligeholdelse er kørt",
                body: run.changes.joined(separator: " "), date: run.ranAt, kind: "System"))
        }
        return items.sorted { $0.date > $1.date }
    }
}

struct ClaudeBriefingView: View {
    @State private var items: [ClaudeBriefingItem] = []
    @State private var showDelivered = false
    /// F096 (Plan 8): Kunne leveringsloggen ikke gemmes, er de viste
    /// indlæg ikke registreret som leverede og vil blive vist igen ved
    /// næste åbning. Det skal stå ærligt i visningen i stedet for at
    /// gentagelsen ligner en fejl i filtreringen.
    @State private var deliveryLogSaveFailed = false

    @ViewBuilder private func openList(for item: ClaudeBriefingItem) -> some View {
        switch item.kind {
        case "Forberedt":
            NavigationLink { ClaudePreparedResultsView() } label: {
                MuseControlLabel(title: "Forberedte resultater", icon: "tray.full")
            }
        case "Forslag":
            NavigationLink { ClaudeImprovementInboxView() } label: {
                MuseControlLabel(title: "Forbedringsforslag", icon: "pencil")
            }
        case "Overdragelse":
            NavigationLink { ClaudeHandoffInboxView() } label: {
                MuseControlLabel(title: "Overdragelser", icon: "person.2")
            }
        case "Mål":
            NavigationLink { ClaudeGoalListView() } label: {
                MuseControlLabel(title: "Mine mål", icon: "pencil.line")
            }
        case "System":
            NavigationLink { ClaudeMaintenanceLogView() } label: {
                MuseControlLabel(title: "Vedligeholdelse", icon: "hammer")
            }
        default: EmptyView()
        }
    }

    var body: some View {
        List {
            Section("Visning") {
                Toggle(isOn: $showDelivered) {
                    MuseControlLabel(title: "Vis også tidligere indlæg", icon: "sun.max")
                }
                    .font(.callout)
                    .onChange(of: showDelivered) { _, _ in reload() }
                if deliveryLogSaveFailed {
                    Text("Listen over viste indlæg kunne ikke gemmes på enheden. De viste indlæg kan derfor blive vist igen ved næste åbning.")
                        .font(.caption).foregroundStyle(.orange)
                }
            }.museRowSurface()
            Section("Din briefing") {
                if items.isEmpty {
                    Text(showDelivered ? "Ingen indlæg endnu." : "Intet nyt. Du kan vise tidligere indlæg ovenfor.")
                        .foregroundStyle(.secondary)
                }
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(item.title).font(.headline)
                            Spacer()
                            Text(item.kind).font(.caption).foregroundStyle(.secondary)
                        }
                        Text(item.body).font(.callout)
                        Text(item.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2).foregroundStyle(.secondary)
                        openList(for: item).buttonStyle(MusePress())
                    }
                    .padding(.vertical, 2)
                }
            }.museRowSurface()
        }.musePageSurface()
        .navigationTitle("Din briefing")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reload() }
    }

    private func reload() {
        let composed = ClaudeBriefingComposer.compose()
        var log = ClaudeDeliveryStore.load()
        if showDelivered {
            items = composed
            return
        }
        items = composed.filter { log.shouldDeliver(content: $0.deliveryKey, kind: "briefing", createdAt: $0.date) }
        for item in items {
            log.record(content: item.deliveryKey, kind: "briefing")
        }
        deliveryLogSaveFailed = !ClaudeDeliveryStore.save(log)
    }
}
