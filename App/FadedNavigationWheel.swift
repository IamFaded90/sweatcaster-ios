import SwiftUI
import UIKit

struct FadedWheelItem: Identifiable {
    let id: String
    let title: String
    let icon: String
    var canPin = true
}

/// Scrolling previews destinations. Only a button press changes the active screen.
struct FadedNavigationWheel: View {
    let items: [FadedWheelItem]
    let selectedID: String
    let homeID: String
    let reduceMotion: Bool
    var surfaceTint: Color? = nil
    let open: (String) -> Void
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(AppStorageKeys.qolHaptics) private var haptics = true
    @AppStorage("fadedai.navigation.pinned-tabs") private var storedPins = "[]"
    @ScaledMetric(relativeTo: .caption) private var itemWidth: CGFloat = 92
    @ScaledMetric(relativeTo: .caption) private var itemHeight: CGFloat = 64
    @State private var centeredPosition: NavigationWheelLoop.Position?
    @State private var showsTabs = false
    @State private var pendingTabID: String?
    @State private var tabSearch = ""

    private var still: Bool { reduceMotion || systemReduceMotion }
    private var dockShape: RoundedRectangle { RoundedRectangle(cornerRadius: 28, style: .continuous) }
    private var usesOpaqueSurface: Bool { reduceTransparency || contrast == .increased }
    private var selectionAccent: Color {
        palette.isDark ? FadedBrand.sky : Color(red: 0.10, green: 0.34, blue: 0.65)
    }
    private var pinnedIDs: [String] {
        let saved = (try? JSONDecoder().decode([String].self, from: Data(storedPins.utf8))) ?? []
        let pinnable = Set(items.filter(\.canPin).map(\.id))
        var seen = Set<String>()
        return Array(saved.filter { pinnable.contains($0) && seen.insert($0).inserted }.prefix(3))
    }
    private var itemIDs: [String] {
        NavigationWheelLoop.order(items.map(\.id), pinned: pinnedIDs, after: homeID)
    }

    var body: some View {
        HStack(spacing: 0) {
            Button { tabSearch = ""; showsTabs = true } label: {
                Image(systemName: "square.grid.2x2")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Alle faner")
            .accessibilityHint("Åbn en fane, eller fastgør den ved Hjem.")
            GeometryReader { geometry in
                wheel(viewportWidth: geometry.size.width)
            }
            .frame(height: itemHeight + 12)
            nextButton
        }
        .foregroundStyle(palette.text)
        .padding(.horizontal, 4)
        .background {
            dockSurface
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onAppear { setImmediately(NavigationWheelLoop.center(selectedID, in: itemIDs)) }
        .onChange(of: selectedID) { _, id in center(on: id) }
        .onChange(of: itemIDs) { _, ids in
            let id = centeredPosition.flatMap { ids.contains($0.itemID) ? $0.itemID : nil } ?? selectedID
            setImmediately(NavigationWheelLoop.center(id, in: ids))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Fanehjul")
        .sensoryFeedback(.selection, trigger: selectedID) { old, new in haptics && old != new }
        .sheet(isPresented: $showsTabs, onDismiss: openPendingTab) { tabsSheet }
    }

    @ViewBuilder private var dockSurface: some View {
        if usesOpaqueSurface {
            dockShape.fill(palette.card)
                .overlay { dockShape.strokeBorder(palette.border) }
        } else if #available(iOS 26.0, *) {
            let tint = surfaceTint ?? palette.card
            Color.clear.glassEffect(.regular.tint(tint.opacity(palette.isDark ? 0.28 : 0.14)), in: dockShape)
        } else {
            dockShape.fill(.regularMaterial)
                .overlay { dockShape.fill((surfaceTint ?? palette.card).opacity(palette.isDark ? 0.35 : 0.28)) }
                .overlay { dockShape.strokeBorder(palette.border) }
        }
    }

    private var tabsSheet: some View {
        let query = tabSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = query.isEmpty ? items : items.filter { $0.title.localizedStandardContains(query) }
        let pinned = pinnedIDs.compactMap { id in matches.first { $0.id == id } }
        let unpinned = matches.filter { !pinnedIDs.contains($0.id) }
        return NavigationStack {
            List {
                if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .listRowBackground(Color.clear)
                }
                if !pinned.isEmpty {
                    Section("Fastgjort") {
                        ForEach(pinned) { tab in
                            tabRow(tab)
                        }
                    }
                }
                if !unpinned.isEmpty {
                    Section {
                        ForEach(unpinned) { tab in tabRow(tab) }
                    } header: {
                        if !pinned.isEmpty { Text("Flere faner") }
                    } footer: {
                        if query.isEmpty { Text("Fastgør op til tre faner. De ligger lige efter Hjem i hjulet.") }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { FadedBackground() }
            .navigationTitle("Alle faner")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $tabSearch, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find en fane")
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { showsTabs = false } } }
        }
    }

    private func tabRow(_ tab: FadedWheelItem) -> some View {
        let pinned = pinnedIDs.contains(tab.id)
        let selected = tab.id == selectedID
        let canAddPin = pinnedIDs.count < 3
        return HStack(spacing: 12) {
            Button {
                pendingTabID = tab.id
                showsTabs = false
            } label: {
                HStack {
                    Label(tab.title, systemImage: tab.icon)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(palette.isDark ? palette.cyan : palette.text)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if tab.canPin {
                Button {
                    togglePin(tab.id)
                } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .foregroundStyle(pinned && palette.isDark ? palette.cyan : pinned ? palette.text : palette.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!pinned && !canAddPin)
                .accessibilityLabel((pinned ? "Frigør " : "Fastgør ") + tab.title)
            }
        }
        .listRowBackground(palette.card)
    }

    private func togglePin(_ id: String) {
        var pins = pinnedIDs
        if let index = pins.firstIndex(of: id) { pins.remove(at: index) }
        else if pins.count < 3 { pins.append(id) }
        if let data = try? JSONEncoder().encode(pins), let saved = String(data: data, encoding: .utf8) {
            storedPins = saved
        }
    }

    private func openPendingTab() {
        guard let id = pendingTabID else { return }
        pendingTabID = nil
        if itemIDs.contains(id) {
            center(on: id)
            open(id)
        }
    }

    private func wheel(viewportWidth: CGFloat) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(NavigationWheelLoop.positions(in: itemIDs)) { position in
                    if let item = items.first(where: { $0.id == position.itemID }) {
                        wheelItem(item, position: position, viewportWidth: viewportWidth)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 6)
        }
        .contentMargins(.horizontal, max(0, (viewportWidth - itemWidth) / 2), for: .scrollContent)
        .coordinateSpace(name: "faded-navigation-wheel")
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $centeredPosition, anchor: .center)
        .onScrollPhaseChange { _, phase in
            if phase == .idle,
               let middle = NavigationWheelLoop.recentered(centeredPosition, in: itemIDs),
               middle != centeredPosition {
                setImmediately(middle)
            }
        }
    }

    private func wheelItem(_ item: FadedWheelItem, position: NavigationWheelLoop.Position, viewportWidth: CGFloat) -> some View {
        let motionless = still
        return tab(item, position: position)
            .frame(width: itemWidth, height: itemHeight)
            .visualEffect { content, proxy in
                let halfWidth: CGFloat = max(viewportWidth / 2, 1)
                let distance: CGFloat = proxy.frame(in: .named("faded-navigation-wheel")).midX - viewportWidth / 2
                let position: CGFloat = min(1, max(-1, distance / halfWidth))
                let scale: CGFloat = motionless ? 1 : 1 - abs(position) * 0.04
                let angle: Double = motionless ? 0 : Double(position) * -8
                let offset: CGFloat = motionless ? 0 : abs(position) * 2
                return content
                    .scaleEffect(scale)
                    .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0))
                    .offset(y: offset)
            }
    }

    private func tab(_ item: FadedWheelItem, position: NavigationWheelLoop.Position) -> some View {
        let selected = item.id == selectedID
        return Button { move(to: position); open(item.id) } label: {
            VStack(spacing: 4) {
                Image(systemName: UIImage(systemName: item.icon) == nil ? "square.grid.2x2.fill" : item.icon)
                    .font(.title3)
                Text(item.title).font(.caption2.bold()).lineLimit(2).multilineTextAlignment(.center)
                Capsule().fill(selected ? selectionAccent : Color.clear).frame(width: 20, height: 3)
            }
            .foregroundStyle(selected || usesOpaqueSurface ? palette.text : palette.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(usesOpaqueSurface ? palette.raised : selectionAccent.opacity(palette.isDark ? 0.15 : 0.12))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityHint("Åbner fanen")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var nextButton: some View {
        Button { step(1) } label: {
            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Drej til næste fane")
        .accessibilityAction(named: Text("Drej til forrige fane")) { step(-1) }
        .disabled(items.count < 2)
    }

    private func step(_ offset: Int) {
        guard let next = NavigationWheelLoop.step(from: centeredPosition, by: offset, in: itemIDs) else { return }
        if let current = centeredPosition, abs(next.cycle - current.cycle) > 1 { setImmediately(next) }
        else { move(to: next) }
    }

    private func center(on id: String) {
        guard let next = NavigationWheelLoop.nearest(id, to: centeredPosition, in: itemIDs) else { return }
        move(to: next)
    }

    private func move(to position: NavigationWheelLoop.Position) {
        if still { setImmediately(position) }
        else { withAnimation(.easeInOut(duration: 0.25)) { centeredPosition = position } }
    }

    private func setImmediately(_ position: NavigationWheelLoop.Position?) {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { centeredPosition = position }
    }
}
