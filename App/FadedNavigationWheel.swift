import CastBrowserFeature
import SwiftUI
import UIKit

struct FadedWheelItem: Identifiable {
    let id: String
    let title: String
    let icon: String
    var canPin = true
}

private struct WheelArtwork: View {
    let item: FadedWheelItem
    var compact = false
    @Environment(\.fadedPalette) private var palette

    private var picture: Image? {
        switch item.id {
        case "Brain", "PrivateChat", "attention", "all-tabs", "more": return nil
        case "images": return MuseTool.photo.artwork
        case "phone-ai": return MusePlace.buttonImage("cpu", palette: palette)
        case "Gallery": return MuseTool.camera.artwork
        default: return MusePlace.buttonImage(item.icon, palette: palette)
        }
    }

    var body: some View {
        Group {
            if let picture {
                MuseThumbnail(image: picture, height: compact ? 24 : 42, radius: compact ? 7 : 11)
                    .frame(width: compact ? 33 : 58)
            } else {
                Image(systemName: UIImage(systemName: item.icon) == nil ? "square.grid.2x2" : item.icon)
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: compact ? 33 : 58, height: compact ? 24 : 42)
            }
        }.accessibilityHidden(true)
    }
}

// One treatment for the wheel, fixed bar and editor preview.
private struct FadedDockSelection: ViewModifier {
    let selected: Bool
    @Environment(\.fadedPalette) private var palette
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    func body(content: Content) -> some View {
        let board = palette.theme == .faded && !opaque && contrast != .increased
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        content
            .foregroundStyle(selected ? (board ? palette.cyan : palette.isNormal ? palette.lime : palette.onIris) : palette.text)
            .background {
                if selected {
                    if board {
                        shape.fill(RadialGradient(colors: [palette.cyan.opacity(0.15), .clear],
                                                  center: .center, startRadius: 0, endRadius: 35))
                    } else if palette.isNormal {
                        shape.fill(palette.raised)
                            .overlay(alignment: .bottom) {
                                Capsule().fill(palette.lime).frame(width: 20, height: 2)
                            }
                    } else {
                        shape.fill(palette.iris)
                    }
                }
            }
    }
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
    private var available: [String] { items.map(\.id) }
    private var preview: [String?] {
        let routes = mode.visible(available, pinned: pins, home: home, selected: home, custom: [home] + draft + pins)
        let sample = Array(NavigationWheelLoop.shortcuts(routes, home: home, pinned: pins).prefix(3))
        return [sample.first, sample.dropFirst().first, home, sample.dropFirst(2).first, "all-tabs"]
    }
    private var excluded: [FadedWheelItem] { items.filter { $0.id != home && !draft.contains($0.id) && !pins.contains($0.id) } }
    var body: some View {
        List {
            Section("Forhåndsvisning") {
                let slots = preview
                HStack(spacing: 2) {
                    ForEach(slots.indices, id: \.self) { index in
                        Group {
                            if let key = slots[index], let item = (key == "all-tabs" ? FadedWheelItem(id: key, title: "Alle faner", icon: "square.grid.2x2") : items.first(where: { $0.id == key })) {
                                WheelArtwork(item: item, compact: true)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .modifier(FadedDockSelection(selected: key == home))
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(item.title)
                            } else {
                                Color.clear.frame(height: 44).accessibilityHidden(true)
                            }
                        }.frame(minWidth: 0, maxWidth: .infinity)
                    }
                }
            }.museRowSurface()
            Section {
                ForEach(draft, id: \.self) { id in
                    if let item = items.first(where: { $0.id == id }) {
                        HStack {
                            WheelArtwork(item: item, compact: true)
                            Text(item.title)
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
                Text("Hjem står fast i midten. Træk for at flytte de andre genveje. Skjul fjerner kun genvejen fra dette hjul.")
            }.museRowSurface()
            if !excluded.isEmpty {
                Section("Skjult i hjulet") {
                    ForEach(excluded) { item in
                        Button { draft.append(item.id) } label: {
                            HStack {
                                WheelArtwork(item: item, compact: true)
                                Text(item.title)
                                Spacer()
                                Image(systemName: "plus.circle")
                            }.frame(minHeight: 44)
                        }.accessibilityLabel("Tilføj " + item.title)
                    }
                }.museRowSurface()
            }
            if existing != nil {
                Button("Slet min tilpasning", role: .destructive) { reset = true }
                    .confirmationDialog("Gendan dette hjul? Dine faner, fastgørelser og andre hjul bevares.", isPresented: $reset, titleVisibility: .visible) {
                        Button("Gendan " + mode.rawValue, role: .destructive) { save(nil); dismiss() }
                    }
            }
        }
        .musePageSurface()
        .environment(\.editMode, .constant(.active))
        .navigationTitle(mode.rawValue)
        .onAppear {
            draft = mode.visible(available, pinned: [], home: home, selected: home, custom: existing).filter { $0 != home && !pins.contains($0) }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Gem") {
                    let dormant = (existing ?? []).filter { !available.contains($0) }
                    save([home] + draft + pins + dormant)
                    dismiss()
                }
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
    @AppStorage("fadedai.navigation.collapsed.v1") private var collapsed = false
    @State private var forward = true
    @State private var firstRoute: String?
    @AppStorage("fadedai.navigation.fixed.v1") private var fixed = false
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var pendingTabID: String?
    @State private var tabSearch = ""
    @State private var editingDock = false

    private var still: Bool { reduceMotion || systemReduceMotion }
    private var dockShape: RoundedRectangle { RoundedRectangle(cornerRadius: fixed ? 34 : 28, style: .continuous) }
    private var usesOpaqueSurface: Bool { palette.theme == .oled || reduceTransparency || contrast == .increased }
    private var boardStyle: Bool { palette.theme == .faded && !usesOpaqueSurface }
    private var dockAccent: Color { boardStyle ? FadedBoardTheme.accent : palette.lime }
    private var dockTint: Color { surfaceTint ?? (boardStyle ? FadedBoardTheme.glassTint : palette.card) }
    private static let mediaPins = ["Music", "Entertainment", "Library"]
    @State private var confirmMediaPins = false
    private func useMediaDock() {
        guard Self.mediaPins.allSatisfy({ id in items.contains { $0.canPin && $0.id == id } }),
              let data = try? JSONEncoder().encode(Self.mediaPins) else { return }
        storedPins = String(decoding: data, as: UTF8.self)
        collapsed = false
        fixed = true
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
        let visible = layout.visible(items.map(\.id), pinned: pinnedIDs, home: homeID, selected: selectedID, custom: customLayouts[layout.id])
        return NavigationWheelLoop.shortcuts(visible, home: homeID, pinned: pinnedIDs)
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
            Text("Hjem står fast i midten. Dine fastgjorte genveje vises først i hjulet.")
        }
        .museRowSurface()
    }

    private var fixedItems: [FadedWheelItem] {
        let home = FadedWheelItem(id: homeID, title: "Hjem", icon: "house")
        let defaults = [FadedWheelItem(id: "Notes", title: "Chat", icon: FadedActionSymbol.chat),
                        FadedWheelItem(id: "Continue", title: "Arbejde", icon: FadedActionSymbol.work),
                        FadedWheelItem(id: "create", title: "Skab", icon: "sparkles")]
        let all = [home] + defaults + items
        let ids = NavigationWheelLoop.fixedRoutes(available: items.map(\.id), pinned: pinnedIDs, home: homeID)
        return ids.compactMap { id in all.first { $0.id == id } }
    }

    private var home: FadedWheelItem {
        FadedWheelItem(id: homeID, title: "Hjem", icon: "house.fill", canPin: false)
    }

    private func showLibrary() {
        tabSearch = ""
        editingDock = false
        showsTabs = true
    }

    private func shortcut(_ item: FadedWheelItem, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Group {
                    if boardStyle && [homeID, "Notes", "Continue", "create", "more", "all-tabs"].contains(item.id) {
                        Image(systemName: boardSymbol(item))
                            .font(.system(size: 21, weight: .medium))
                            .frame(width: 33, height: 24)
                            .shadow(color: selected ? dockAccent.opacity(0.45) : .clear, radius: 5)
                            .accessibilityHidden(true)
                    } else {
                        WheelArtwork(item: item, compact: true)
                    }
                }.scaleEffect(still || !selected ? 1 : 1.07)
                if !compactHeight {
                    Text(item.title).font(.caption.weight(.semibold))
                        .multilineTextAlignment(.center).lineLimit(2)
                        .minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 5)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: compactHeight ? 44 : 55)
            .modifier(FadedDockSelection(selected: selected))
            .contentShape(Rectangle())
        }
        .buttonStyle(FadedPressStyle())
        .accessibilityLabel(item.title)
        .accessibilityShowsLargeContentViewer { Label(item.title, systemImage: item.icon) }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func boardSymbol(_ item: FadedWheelItem) -> String {
        if item.id == homeID { return "house.fill" }
        switch item.id {
        case "Notes": return FadedActionSymbol.chat
        case "Continue": return FadedActionSymbol.work
        case "create": return "square.3.layers.3d"
        case "more", "all-tabs": return "ellipsis"
        default: return item.icon
        }
    }

    private func compactButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title).font(.caption.bold()).lineLimit(2)
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(FadedPressStyle())
    }

    private var anchoredHome: some View {
        shortcut(home, selected: selectedID == homeID) {
            firstRoute = nil
            open(homeID)
        }
        .frame(width: largeLabels ? 82 : 60)
        .accessibilityHint("Hold nede for at tilpasse genvejene")
        .contextMenu {
            Button("Alle faner", systemImage: "square.grid.2x2", action: showLibrary)
            Button(collapsed ? "Vis genveje" : "Skjul genveje",
                   systemImage: collapsed ? "chevron.up" : "chevron.down") { collapsed.toggle() }
        }
    }

    private var largeLabels: Bool { textSize >= .xxLarge && verticalSize != .compact }
    private var compactHeight: Bool { textSize >= .xxLarge && verticalSize == .compact }
    private var library: some View {
        shortcut(FadedWheelItem(id: "all-tabs", title: "Alle faner", icon: "square.grid.2x2"),
                 selected: false, action: showLibrary)
    }

    private func destination(_ item: FadedWheelItem) -> some View {
        let active = fixed && !fixedItems.contains(where: { $0.id == selectedID }) ? "more" : selectedID
        return shortcut(item, selected: item.id == active) { open(item.id) }
            .contextMenu {
                Button("Alle faner", systemImage: "square.grid.2x2", action: showLibrary)
            }
    }

    private var sideLayout: AnyLayout {
        largeLabels ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
    }

    private func slot(_ id: String?) -> some View {
        Group {
            if let id, let item = items.first(where: { $0.id == id }) {
                destination(item)
                    .id(id)
                    .transition(still ? .identity : .asymmetric(
                        insertion: .move(edge: forward ? .trailing : .leading),
                        removal: .move(edge: forward ? .leading : .trailing)))
            } else {
                Color.clear.frame(height: 1).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity)
        .clipped()
    }

    private var rollingDock: some View {
        let ids = NavigationWheelLoop.window(itemIDs, startingAt: firstRoute, count: 3)
        return HStack(spacing: 2) {
            sideLayout {
                slot(ids.first)
                slot(ids.dropFirst().first)
            }.frame(minWidth: 0, maxWidth: .infinity)
            anchoredHome
            sideLayout {
                slot(ids.dropFirst(2).first)
                library
            }.frame(minWidth: 0, maxWidth: .infinity)
        }
        .contentShape(Rectangle())
        .highPriorityGesture(DragGesture(minimumDistance: 16).onEnded { value in
            rotate(NavigationWheelLoop.swipeStep(horizontal: Double(value.translation.width),
                                                vertical: Double(value.translation.height)))
        })
        .accessibilityAction(named: Text("Næste genvej")) { rotate(1) }
        .accessibilityAction(named: Text("Forrige genvej")) { rotate(-1) }
    }

    private var quickDock: some View {
        let sides = fixedItems.filter { $0.id != homeID }
        return HStack(spacing: 2) {
            sideLayout {
                ForEach(Array(sides.prefix(2))) { item in destination(item) }
            }.frame(minWidth: 0, maxWidth: .infinity)
            anchoredHome
            sideLayout {
                ForEach(Array(sides.dropFirst(2))) { item in destination(item) }
            }.frame(minWidth: 0, maxWidth: .infinity)
        }
    }

    var body: some View {
        Group {
            if collapsed {
                HStack(spacing: 2) {
                    compactButton("Alle faner", icon: "square.grid.2x2", action: showLibrary)
                    compactButton("Hjem", icon: "house.fill") { firstRoute = nil; open(homeID) }
                        .accessibilityAddTraits(selectedID == homeID ? .isSelected : [])
                    compactButton("Vis", icon: "chevron.up") { collapsed = false }
                        .accessibilityLabel("Vis genveje")
                }
            } else if fixed { quickDock }
            else { rollingDock }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.vertical, collapsed ? 0 : 4)
        .foregroundStyle(palette.text)
        .padding(.horizontal, 4)
        .background {
            dockSurface
                .background {
                    if boardStyle && surfaceTint == nil {
                        dockShape.fill(FadedBoardTheme.screenGradient.opacity(0.83))
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .animation(FadedMotion.navigationAnimation(reduceMotion: still), value: selectedID)
        .animation(still ? nil : .easeInOut(duration: 0.18), value: collapsed)
        .onAppear { reveal(selectedID) }
        .onChange(of: fixed) { _, _ in reveal(selectedID) }
        .onChange(of: selectedID) { _, id in reveal(id) }
        .onChange(of: itemIDs) { _, _ in firstRoute = nil; reveal(selectedID) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(fixed ? "Faner" : "Fanehjul")
        .sensoryFeedback(.selection, trigger: selectedID) { old, new in haptics && old != new }
        .sheet(isPresented: $showsTabs, onDismiss: openPendingTab) { tabsSheet }
    }

    @ViewBuilder private var dockSurface: some View {
        if usesOpaqueSurface {
            dockShape.fill(palette.card)
                .overlay { dockShape.strokeBorder(contrast == .increased ? palette.text : palette.border) }
        } else if #available(iOS 26.0, *) {
            let tint = dockTint
            Color.clear.glassEffect(.regular.tint(tint.opacity(palette.isDark ? 0.42 : 0.14)), in: dockShape)
                .overlay {
                    if palette.isDark {
                        dockShape.strokeBorder(FadedBrand.glint, lineWidth: 0.8)
                    } else {
                        dockShape.strokeBorder(palette.border, lineWidth: 0.8)
                    }
                }
        } else {
            dockShape.fill(.regularMaterial)
                .overlay { dockShape.fill(dockTint.opacity(palette.isDark ? 0.35 : 0.28)) }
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
                    Button {
                        withAnimation(still ? nil : .easeInOut(duration: 0.18)) { editingDock.toggle() }
                    } label: {
                        HStack {
                            Label("Tilpas genveje", systemImage: "slider.horizontal.3")
                            Spacer()
                            Image(systemName: editingDock ? "chevron.up" : "chevron.down")
                        }.frame(minHeight: 44)
                    }
                    .accessibilityValue(editingDock ? "Åben" : "Lukket")
                    .museRowSurface()
                }
                if query.isEmpty && editingDock {
                    Section {
                        Toggle("Vis genveje nederst", isOn: Binding(
                            get: { !collapsed }, set: { collapsed = !$0 }
                        ))
                        Text("Hjem står fast i midten. Tryk på Vis for at få genvejene tilbage. Hold Hjem nede for at skjule dem igen.")
                            .font(.subheadline).foregroundStyle(palette.secondary)
                        Picker("Faner nederst", selection: $fixed) {
                            Text("Uendeligt hjul").tag(false)
                            Text("Faste faner").tag(true)
                        }.pickerStyle(.menu)
                        if !fixed || pinnedIDs != Self.mediaPins {
                            Button {
                                if !pinnedIDs.isEmpty && pinnedIDs != Self.mediaPins { confirmMediaPins = true }
                                else { useMediaDock() }
                            } label: {
                                Label("Fastgør Musik, Film og Code Bot", systemImage: "pin.fill")
                                    .frame(minHeight: 44)
                            }
                            .confirmationDialog("Erstat dine fastgjorte faner?", isPresented: $confirmMediaPins, titleVisibility: .visible) {
                                Button("Brug Musik, Film og Code Bot") { useMediaDock() }
                                Button("Annuller", role: .cancel) {}
                            } message: {
                                Text("Du får fem faste faner med Hjem og Mere. Du kan skifte tilbage til dit hjul, og din tilpassede rækkefølge bevares.")
                            }
                        }
                    } footer: {
                        Text(fixed ? "Fastgør op til tre genveje. De erstatter først Skab, så Arbejde og til sidst Chat. Alle findes stadig under Mere." : "Stryg til begge sider i hjulet. Vælg selv rækkefølge og synlige faner herunder.")
                    }
                    .museRowSurface()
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
                        if query.isEmpty && !fixed { Text("Fastgør op til tre faner, som vises først i hjulet.") }
                    }
                }
            }
            .musePageSurface()
            .tint(dockAccent)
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
                    WheelArtwork(item: tab, compact: textSize.isAccessibilitySize)
                    Text(tab.title).foregroundStyle(palette.text).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(dockAccent)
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
                        .foregroundStyle(pinned ? dockAccent : palette.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!pinned && !canAddPin)
                .accessibilityLabel((pinned ? "Frigør " : "Fastgør ") + tab.title)
            }
        }
        .museRowSurface()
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
        tabSearch = ""
        editingDock = false
        guard let id = pendingTabID else { return }
        pendingTabID = nil
        if items.contains(where: { $0.id == id }) {
            if itemIDs.contains(id) { reveal(id) }
            open(id)
        }
    }

    private func reveal(_ id: String) {
        let routes = itemIDs
        if id == homeID || !routes.contains(id) { firstRoute = nil }
        else if !NavigationWheelLoop.window(routes, startingAt: firstRoute, count: 3).contains(id) {
            firstRoute = id
        }
    }

    private func rotate(_ delta: Int) {
        guard delta != 0, !fixed, !collapsed else { return }
        let routes = itemIDs
        guard routes.count > 3 else { return }
        let origin = firstRoute.flatMap { NavigationWheelLoop.center($0, in: routes) }
        forward = delta > 0
        withAnimation(FadedMotion.navigationAnimation(reduceMotion: still)) {
            firstRoute = NavigationWheelLoop.step(from: origin, by: delta, in: routes)?.itemID
        }
    }
}
