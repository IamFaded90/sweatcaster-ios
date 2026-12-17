import SwiftUI
import UIKit

struct FadedWheelItem: Identifiable {
    let id: String
    let title: String
    let icon: String
    var canPin = true
}

private struct FadedWheelEditor: View {
    let items: [FadedWheelItem]
    let mode: NavigationWheelLoop.Layout
    let home: String
    let pins: [String]
    let existing: [String]?
    let save: ([String]?) -> Void
    @State private var draft: [String] = []
    @State private var reset = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    private var available: [String] { items.map(\.id) }
    private var excluded: [FadedWheelItem] { items.filter { !draft.contains($0.id) && !pins.contains($0.id) } }
    var body: some View {
        List {
            Section("Forhåndsvisning") {
                let ids = mode.visible(available, pinned: pins, home: home, selected: home, custom: draft + pins)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(ids, id: \.self) { key in
                            if let item = items.first(where: { $0.id == key }) {
                                VStack {
                                    Image(systemName: item.icon).font(.title3)
                                    Text(item.title).font(.caption.bold())
                                }.padding(9).frame(minWidth: 75)
                                    .foregroundStyle(key == home ? palette.onIris : palette.text)
                                    .background(key == home ? palette.iris : Color.clear, in: RoundedRectangle(cornerRadius: 15))
                            }
                        }
                    }
                }
            }.listRowBackground(palette.card)
            Section {
                ForEach(draft, id: \.self) { id in
                    if let item = items.first(where: { $0.id == id }) {
                        HStack {
                            Label(item.title, systemImage: item.icon)
                            Spacer()
                            if id != home {
                                Button("Skjul " + item.title, systemImage: "minus.circle") {
                                    draft.removeAll { $0 == id }
                                }.labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44)
                            }
                        }
                    }
                }.onMove { draft.move(fromOffsets: $0, toOffset: $1) }
            } header: {
                Text("I hjulet")
            } footer: {
                Text("Træk for at flytte. Fastgjorte faner følger Hjem. Skjul fjerner kun genvejen fra denne arbejdsform.")
            }.listRowBackground(palette.card)
            if !excluded.isEmpty {
                Section("Skjult i hjulet") {
                    ForEach(excluded) { item in
                        Button(item.title, systemImage: "plus.circle") { draft.append(item.id) }
                    }
                }.listRowBackground(palette.card)
            }
            if existing != nil {
                Button("Slet min tilpasning", role: .destructive) { reset = true }
                    .confirmationDialog("Gendan dette hjul? Dine faner, fastgørelser og andre hjul bevares.", isPresented: $reset, titleVisibility: .visible) {
                        Button("Gendan " + mode.rawValue, role: .destructive) { save(nil); dismiss() }
                    }
            }
        }
        .scrollContentBackground(.hidden).background { FadedBackground() }
        .environment(\.editMode, .constant(.active))
        .navigationTitle(mode.rawValue)
        .onAppear {
            draft = mode.visible(available, pinned: [], home: home, selected: home, custom: existing).filter { !pins.contains($0) }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Gem") {
                    let dormant = (existing ?? []).filter { !available.contains($0) }
                    save(draft + pins + dormant)
                    dismiss()
                }.disabled(!draft.contains(home))
            }
        }
    }
}

/// Scrolling previews destinations. Only a button press changes the active screen.
struct FadedNavigationWheel: View {
    let items: [FadedWheelItem]
    let selectedID: String
    let homeID: String
    let reduceMotion: Bool
    var surfaceTint: Color? = nil
    @Binding var showsTabs: Bool
    let open: (String) -> Void
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage(AppStorageKeys.qolHaptics) private var haptics = true
    @AppStorage("fadedai.navigation.pinned-tabs") private var storedPins = "[]"
    @AppStorage("fadedai.navigation.layout") private var layout = NavigationWheelLoop.Layout.original
    @AppStorage("fadedai.navigation.layouts.v1") private var layoutsJSON = "{}"
    @ScaledMetric(relativeTo: .caption) private var itemWidth: CGFloat = 92
    @ScaledMetric(relativeTo: .caption) private var itemHeight: CGFloat = 64
    @State private var centeredPosition: NavigationWheelLoop.Position?
    @AppStorage("fadedai.navigation.fixed.v1") private var fixed = false
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var pendingTabID: String?
    @State private var tabSearch = ""

    private var still: Bool { reduceMotion || systemReduceMotion }
    private var dockShape: RoundedRectangle { RoundedRectangle(cornerRadius: fixed ? 34 : 28, style: .continuous) }
    private var usesOpaqueSurface: Bool { reduceTransparency || contrast == .increased }
    private var selectionAccent: Color {
        palette.iris
    }
    private var pinnedIDs: [String] {
        let saved = (try? JSONDecoder().decode([String].self, from: Data(storedPins.utf8))) ?? []
        let pinnable = Set(items.filter(\.canPin).map(\.id))
        var seen = Set<String>()
        return Array(saved.filter { pinnable.contains($0) && seen.insert($0).inserted }.prefix(3))
    }
    private var customLayouts: [String: [String]] {
        (try? JSONDecoder().decode([String: [String]].self, from: Data(layoutsJSON.utf8))) ?? [:]
    }
    private var itemIDs: [String] {
        layout.visible(items.map(\.id), pinned: pinnedIDs, home: homeID, selected: selectedID, custom: customLayouts[layout.id])
    }
    private func storeLayout(_ ids: [String]?) {
        var customs = customLayouts
        customs[layout.id] = ids
        if let data = try? JSONEncoder().encode(customs) { layoutsJSON = String(decoding: data, as: UTF8.self) }
    }
    private var layoutSection: some View {
        Section {
            Picker("Mit fanehjul", selection: $layout) {
                ForEach(NavigationWheelLoop.Layout.allCases) { mode in Text(mode.rawValue).tag(mode) }
            }
            NavigationLink {
                FadedWheelEditor(items: items, mode: layout, home: homeID, pins: pinnedIDs,
                                 existing: customLayouts[layout.id], save: storeLayout)
            } label: { Label("Tilpas rækkefølge og synlighed", systemImage: "slider.horizontal.3") }
        } header: {
            Text("Arbejdsform")
        } footer: {
            Text("Din åbne fane og dine fastgjorte faner er altid med. Alle faner kan åbnes herfra.")
        }
        .listRowBackground(palette.card)
    }

    private var fixedItems: [FadedWheelItem] {
        let home = FadedWheelItem(id: homeID, title: "Hjem", icon: "house")
        let defaults = [FadedWheelItem(id: "Notes", title: "Chat", icon: "bubble.left.and.bubble.right"),
                        FadedWheelItem(id: "Continue", title: "Arbejde", icon: "tray.full"),
                        FadedWheelItem(id: "create", title: "Skab", icon: "sparkles")]
        let all = [home] + defaults + items
        let ids = NavigationWheelLoop.fixedRoutes(available: items.map(\.id), pinned: pinnedIDs, home: homeID)
        return ids.compactMap { id in all.first { $0.id == id } }
    }

    private var quickDock: some View {
        let destinations = fixedItems
        let active = destinations.contains { $0.id == selectedID } ? selectedID : "more"
        return HStack(spacing: 1) {
            ForEach(destinations) { item in
                let selected = active == item.id
                Button { open(item.id) } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon).font(.system(size: 21, weight: .medium))
                            .symbolVariant(selected ? .fill : .none).frame(height: 24)
                        if !textSize.isAccessibilitySize {
                            Text(item.title).font(.caption.weight(.semibold))
                                .lineLimit(1).minimumScaleFactor(0.74).dynamicTypeSize(...DynamicTypeSize.xLarge)
                        }
                    }
                    .foregroundStyle(selected ? palette.onIris : palette.text)
                    .frame(maxWidth: .infinity, minHeight: 55)
                    .background { if selected {
                        Capsule().fill(palette.iris)
                            .overlay { if !usesOpaqueSurface && palette.theme == .faded {
                                Capsule().fill(FadedBrand.gradient)
                                    .overlay { Capsule().strokeBorder(FadedBrand.glint, lineWidth: 1) }
                            } }
                    } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(item.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .contextMenu { Button("Alle faner", systemImage: "square.grid.2x2") { tabSearch = ""; showsTabs = true } }
            }
        }.padding(.vertical, 5).padding(.horizontal, 1)
    }

    var body: some View {
        Group {
          if fixed { quickDock } else {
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
          }
        }
        .foregroundStyle(palette.text)
        .padding(.horizontal, 4)
        .background {
            dockSurface
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onAppear { setImmediately(NavigationWheelLoop.center(selectedID, in: itemIDs)) }
        .onChange(of: fixed) { _, isFixed in
            if !isFixed { setImmediately(NavigationWheelLoop.center(selectedID, in: itemIDs)) }
        }
        .onChange(of: selectedID) { _, id in center(on: id) }
        .onChange(of: itemIDs) { _, ids in
            let id = centeredPosition.flatMap { ids.contains($0.itemID) ? $0.itemID : nil } ?? selectedID
            setImmediately(NavigationWheelLoop.center(id, in: ids))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(fixed ? "Faner" : "Fanehjul")
        .sensoryFeedback(.selection, trigger: selectedID) { old, new in haptics && old != new }
        .sheet(isPresented: $showsTabs, onDismiss: openPendingTab) { tabsSheet }
    }

    @ViewBuilder private var dockSurface: some View {
        if usesOpaqueSurface {
            dockShape.fill(palette.card)
                .overlay { dockShape.strokeBorder(palette.border) }
        } else if #available(iOS 26.0, *) {
            let tint = surfaceTint ?? palette.card
            Color.clear.glassEffect(.regular.tint(tint.opacity(palette.isDark ? 0.42 : 0.14)), in: dockShape)
                .overlay { if palette.isDark { dockShape.strokeBorder(FadedBrand.glint, lineWidth: 0.8) } }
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
                if query.isEmpty {
                    Section {
                        Picker("Faner nederst", selection: $fixed) {
                            Text("Uendeligt hjul").tag(false)
                            Text("Faste faner").tag(true)
                        }.pickerStyle(.segmented)
                    } footer: {
                        Text(fixed ? "Fastgør op til tre genveje. De erstatter først Skab, så Arbejde og til sidst Chat. Alle findes stadig under Mere." : "Stryg til begge sider i hjulet. Vælg selv rækkefølge og synlige faner herunder.")
                    }
                    if !fixed { layoutSection }
                }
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
                        if query.isEmpty && !fixed { Text("Fastgør op til tre faner. De ligger lige efter Hjem i hjulet.") }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { FadedBackground() }
            .navigationTitle("Alle faner")
            .onDisappear { tabSearch = "" }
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
        if items.contains(where: { $0.id == id }) {
            if itemIDs.contains(id) { center(on: id) }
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

            }
            .foregroundStyle(selected ? palette.onIris : palette.text)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 16)
                        .fill(selectionAccent)
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
                                LinearGradient(colors: [selectionAccent.opacity(0.45), .clear, selectionAccent.opacity(0.16)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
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
