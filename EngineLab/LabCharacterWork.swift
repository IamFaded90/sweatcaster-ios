import SwiftUI
import PhoneAgentCore

enum LabWorkScope: String, CaseIterable {
    case overview = "Alle", waiting = "Til dig", active = "I gang", completed = "Afsluttet"

    // During generation, LabChat publishes new plan receipts in rows before refreshing
    // ownerRows. Take only the active bot's live records and preserve its other threads.
    static func snapshot(owner: UUID, stored: [AgentRecord], live: [AgentRecord]) -> [AgentRecord] {
        var ids = Set<UUID>()
        return (live + stored).filter { $0.owner == owner && ids.insert($0.id).inserted }
    }

    private func accepts(_ state: AgentRecord.State) -> Bool {
        guard self != .overview else { return true }
        switch state {
        case .running, .queued: return self == .active
        case .awaitingApproval, .paused, .needsHelp: return self == .waiting
        case .completed: return self == .completed
        }
    }

    private static func rank(_ state: AgentRecord.State) -> Int {
        switch state {
        case .running: 0
        case .awaitingApproval: 1
        case .queued: 2
        default: 3
        }
    }

    func ordered(_ rows: [AgentRecord]) -> [AgentRecord] {
        rows.filter { accepts($0.state) }.sorted {
            let priority = Self.rank($0.state), other = Self.rank($1.state)
            return priority == other ? $0.updated > $1.updated : priority < other
        }
    }

    static func mood(for state: AgentRecord.State?) -> LabHumanMood {
        switch state {
        case .running: .working
        case .queued, .awaitingApproval: .waiting
        case .paused: .paused
        case .needsHelp: .failed
        case .completed: .finished
        case nil: .idle
        }
    }
}

struct LabCharacterWork: View {
    @ObservedObject var chat: LabChat
    let dismissProfile: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var scope = LabWorkScope.overview

    var body: some View {
        let tasks = scope.ordered(LabWorkScope.snapshot(owner: chat.bot.id, stored: chat.ownerRows, live: chat.rows))
        let focus = tasks.first
        let progress = focus?.verifiedPlanProgress
        LazyVStack(alignment: .leading, spacing: 16) {
            stage(focus == nil && chat.busy && scope == .overview ? .working : LabWorkScope.mood(for: focus?.state))
            HStack(alignment: .firstTextBaseline) {
                Text("Arbejde").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if let progress {
                    Text("\(progress.done) af \(progress.total)")
                        .font(.headline.monospacedDigit())
                        .accessibilityLabel("\(progress.done) af \(progress.total) bekræftede plantrin")
                }
                Menu {
                    Picker("Opgaver", selection: $scope) {
                        ForEach(LabWorkScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    Image(systemName: scope == .overview ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .font(.title2).frame(width: 44, height: 44)
                }.accessibilityLabel("Filtrér opgaver").accessibilityValue(scope.rawValue)
            }
            if let progress {
                LabCharacterProgress(done: progress.done, total: progress.total)
            } else if focus?.state == .running || (chat.busy && scope == .overview && focus == nil) {
                HStack {
                    if !reduced { ProgressView() }
                    Text(chat.status.isEmpty ? "Arbejder" : chat.status).font(.subheadline)
                }
            }
            if scope != .overview {
                Button("Vis alle · \(scope.rawValue)", systemImage: "xmark.circle") { scope = .overview }
                    .font(.subheadline)
            }
            if scope == .active || scope == .overview {
                let active = tasks.filter { $0.state == .running || $0.state == .queued }
                if active.count > 1 {
                    VStack(alignment: .leading, spacing: 12) {
                        let running = active.filter { $0.state == .running }.count
                        Text("\(running) i gang · \(active.count - running) i kø")
                            .font(.headline).accessibilityAddTraits(.isHeader)
                        ForEach(active) { row in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.goal).lineLimit(2)
                                if row.state == .queued {
                                    Label("Venter i kø", systemImage: "clock")
                                } else if let p = row.verifiedPlanProgress, p.total > 0 {
                                    ProgressView(value: Double(p.done), total: Double(p.total))
                                    Text("\(p.done) af \(p.total) trin bekræftet").monospacedDigit()
                                } else {
                                    Label("I gang · ingen bekræftede trin endnu", systemImage: "ellipsis.circle")
                                }
                            }.accessibilityElement(children: .combine)
                        }
                    }.font(.subheadline).padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
            }
            if tasks.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: "tray")
            } else {
                ForEach(tasks) { task in
                    LabCharacterTask(item: task, busy: chat.busy) {
                        if chat.openTask(task) { dismissProfile() }
                    }
                }
            }
        }
        .animation(reduced ? nil : .easeInOut(duration: 0.22), value: focus?.id)
    }

    private var emptyTitle: String {
        switch scope {
        case .overview: "Ingen opgaver endnu"
        case .active: "Ingen aktive opgaver"
        case .waiting: "Intet venter på dig"
        case .completed: "Ingen afsluttede opgaver"
        }
    }

    private func stage(_ mood: LabHumanMood) -> some View {
        ZStack {
            LinearGradient(colors: [.clear, .orange.opacity(0.08), .black.opacity(0.36)],
                           startPoint: .top, endPoint: .bottom)
            // A diffuse plant silhouette and desk light sit behind the original artwork.
            HStack {
                ZStack {
                    Rectangle().fill(.black.opacity(0.5)).frame(width: 4, height: 118).offset(y: 62)
                    ForEach(0..<5, id: \.self) { i in
                        Ellipse()
                            .fill(i % 2 == 0 ? Color.mint.opacity(0.14) : Color.yellow.opacity(0.13))
                            .frame(width: 23, height: 68)
                            .rotationEffect(.degrees(Double(i - 2) * 55), anchor: .bottom)
                    }
                }.blur(radius: 8).offset(x: 28, y: -44)
                Spacer()
            }
            RadialGradient(colors: [.orange.opacity(0.35), .orange.opacity(0)],
                           center: UnitPoint(x: 0.82, y: 0.48), startRadius: 6, endRadius: 154)
            VStack(spacing: 0) {
                Rectangle().fill(.black.opacity(0.4)).frame(width: 2, height: 59)
                Ellipse().fill(LinearGradient(colors: [.black.opacity(0.62), .orange], startPoint: .top, endPoint: .bottom))
                    .frame(width: 60, height: 22)
                    .overlay(alignment: .bottom) {
                        Ellipse().fill(.yellow.opacity(0.86)).frame(width: 58, height: 6)
                            .shadow(color: .orange, radius: 8)
                    }
                Spacer()
            }.frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 22).blur(radius: 2.5)
            // Show a still at the desk for the empty state, only animate a real task.
            LabCharacterPreview(bot: chat.bot, mood: mood == .idle ? .working : mood,
                                portrait: false, animate: mood != .idle)
                .frame(width: 292, height: 292)
                .offset(y: 14)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.82), .init(color: .clear, location: 1)],
                                     startPoint: .leading, endPoint: .trailing))
        }
        .frame(maxWidth: .infinity).frame(height: 252).clipped()
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                     .init(color: .black, location: 0.77), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .padding(.horizontal, -20).padding(.bottom, -42)
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct LabCharacterProgress: View {
    let done: Int
    let total: Int
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let ratio = Double(done) / Double(max(1, total))
        VStack(spacing: 17) {
            if total > 1 && total <= 8 {
                HStack(spacing: 0) {
                    ForEach(0..<total, id: \.self) { index in
                        if index > 0 {
                            Rectangle().fill(index < done ? Color.mint : Color.secondary.opacity(0.44)).frame(height: 3)
                        }
                        Image(systemName: index < done ? "checkmark.circle.fill" : index == done ? "circle.inset.filled" : "circle")
                            .font(.title3).foregroundStyle(index <= done ? Color.mint : Color.secondary)
                    }
                }.padding(.horizontal, 8)
            }
            HStack(spacing: 18) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.09))
                        Capsule().fill(LinearGradient(colors: [.mint, .mint.opacity(0.65)], startPoint: .leading, endPoint: .trailing))
                            .frame(width: proxy.size.width * CGFloat(ratio))
                    }
                }.frame(height: 16)
                Text(ratio.formatted(.percent.precision(.fractionLength(0)))).font(.headline.monospacedDigit())
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .labGlass(in: Capsule())
        }
        .animation(reduced ? nil : .easeInOut(duration: 0.3), value: done)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bekræftede plantrin")
        .accessibilityValue(ratio.formatted(.percent.precision(.fractionLength(0))))
    }
}

struct LabCharacterTask: View {
    let item: AgentRecord
    let busy: Bool
    let open: () -> Void
    @State private var expanded = false
    @Environment(\.dynamicTypeSize) private var typeSize
    private var approval: Bool { item.state == .awaitingApproval }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: symbol).font(.title2)
                            .frame(width: 44, height: 52)
                            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.goal).font(.headline).lineLimit(expanded ? nil : 2)
                            HStack(spacing: 4) {
                                Text(shortStatus)
                                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
                            }.font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(expanded ? "Skjul detaljer" : "Vis detaljer og plan")
                if !typeSize.isAccessibilitySize { openButton }
            }
            if typeSize.isAccessibilitySize { openButton }
            if expanded {
                Divider()
                Text(item.created, format: .dateTime.day().month().hour().minute())
                    .font(.caption).foregroundStyle(.secondary)
                Text(item.message).font(.callout)
                if let action = item.pending, approval {
                    Text(Self.stepTitle(action.tool)).font(.headline)
                    Text(verbatim: action.input).font(.body.monospaced()).textSelection(.enabled)
                }
                if let plan = item.workPlan, !plan.tools.isEmpty {
                    Text(plan.planSource == "model" ? "Agentens arbejdsplan" : "Forventede trin").font(.headline)
                    ForEach(plan.tools.indices, id: \.self) { index in
                        Text("\(index + 1). \(Self.stepTitle(plan.tools[index]))")
                    }
                    if let criterion = plan.completionCheck, !criterion.isEmpty {
                        Label(criterion, systemImage: "flag.checkered")
                    }
                }
                if !item.receipts.isEmpty {
                    Text("Udførte trin").font(.headline)
                    ForEach(item.receipts) { receipt in
                        Label(Self.stepTitle(receipt.tool), systemImage: item.deletedResults.contains(receipt.id)
                              ? "trash" : receipt.verified ? "checkmark.circle" : "questionmark.circle")
                    }
                }
                Button("Åbn tråden", systemImage: "arrow.up.right", action: open).disabled(busy)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .labGlass(in: RoundedRectangle(cornerRadius: 20))
    }

    private var openButton: some View {
        Button(action: open) {
            if approval {
                Text("Gennemgå").font(.subheadline.bold()).foregroundStyle(.black)
                    .padding(.horizontal, 10).frame(minHeight: 44)
                    .background(Color(red: 1, green: 0.65, blue: 0.32), in: RoundedRectangle(cornerRadius: 14))
            } else {
                Image(systemName: item.state == .completed ? "checkmark.circle.fill" : "arrow.up.right.circle")
                    .font(.title2).frame(width: 44, height: 44)
                    .foregroundStyle(item.state == .completed ? Color.mint : Color.primary)
            }
        }
        .buttonStyle(.plain).disabled(busy)
        .accessibilityLabel(approval ? "Gennemgå i chatten" : "Åbn tråden")
    }

    private var shortStatus: String {
        switch item.state {
        case .queued: "I kø"
        case .running: "Arbejder"
        case .awaitingApproval: "Afventer dig"
        case .paused: "På pause"
        case .completed: "Afsluttet"
        case .needsHelp: "Kræver hjælp"
        }
    }

    private var symbol: String {
        if approval { return "checkmark.shield" }
        if item.photoInput != nil { return "photo" }
        if item.hasSharedFile == true { return "paperclip" }
        switch item.pending?.tool ?? item.receipts.last?.tool {
        case "web_search", "web_read": return "globe"
        case "mail_find", "mail_read": return "envelope"
        case "document_create": return "doc.text"
        case "calculator": return "function"
        case "workspace_list", "workspace_read": return "folder"
        default: return "bubble.left"
        }
    }

    static func stepTitle(_ tool: String) -> String {
        switch tool {
        case "web_search": "Søg på nettet"
        case "web_read": "Læs kilden"
        case "mail_find": "Find relevante mails"
        case "mail_read": "Læs mailtråden"
        case "source_read": "Læs det valgte bilag"
        case "workspace_list": "Find arbejdsfiler"
        case "workspace_read": "Læs arbejdsfilen"
        case "calculator": "Kontrollér beregningen"
        case "document_create": "Opret dokumentet"
        default: tool.replacingOccurrences(of: "_", with: " ")
        }
    }
}
