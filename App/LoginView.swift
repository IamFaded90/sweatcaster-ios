// Filnavn: App/LoginView.swift
// Manual PC pairing and time-limited QR scanning.
import AVFoundation
import SwiftUI
import UIKit

struct LoginView: View {
    private enum ManualField: Equatable { case address, token, connection }

    let model: Model
    let close: (() -> Void)?
    let openLocalChat: () -> Void
    let openLocalStudio: () -> Void
    let openLocalBots: () -> Void
    let exportDiagnostics: () -> Void

    @Environment(\.fadedPalette) private var palette
    @AppStorage(AppStorageKeys.qolHaptics) private var haptics = true
    @State private var profile: ConnectionProfile
    @State private var address: String
    @State private var token = ""
    @State private var scannedPairing: PairingQRCode?
    @State private var testedQRAddress: String?
    @State private var qrError: String?
    @State private var manualError: (field: ManualField, text: String)?
    @State private var pingNotice: String?
    @State private var manualExpanded = false
    @State private var diagnosticsExpanded = false
    @State private var attemptedConnection = false
    @State private var connecting = false
    @State private var scanning = false
    @State private var scanHint = PairingQRTarget.Selection.searching.hint
    @State private var torchOn = false
    @State private var torchReady = false
    @State private var pinging = false

    init(model: Model, close: (() -> Void)? = nil,
         openLocalChat: @escaping () -> Void = {}, openLocalStudio: @escaping () -> Void = {},
         openLocalBots: @escaping () -> Void = {},
         exportDiagnostics: @escaping () -> Void = {}) {
        self.model = model
        self.close = close
        self.openLocalChat = openLocalChat
        self.openLocalStudio = openLocalStudio
        self.openLocalBots = openLocalBots
        self.exportDiagnostics = exportDiagnostics
        _profile = State(initialValue: model.activeProfile)
        _address = State(initialValue: model.savedAddresses[model.activeProfile] ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: FadedSpacing.m) {
                    loginHeading
                    if manualExpanded {
                        manualSection
                    } else {
                        qrSection
                        manualShortcut
                    }
                    if close == nil { phoneSection }
                    diagnosticsSection
                }
                .padding(FadedSpacing.edge)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(FadedBackground())
            .onChange(of: manualExpanded) { _, _ in pingNotice = nil }
            .toolbar(close == nil ? .hidden : .visible, for: .navigationBar)
            .sheet(isPresented: $scanning) {
                NavigationStack {
                    PairingQRScanner(torchOn: $torchOn, torchReady: $torchReady, hint: $scanHint, finish: finishScan)
                        .overlay {
                            Canvas { context, size in
                                let frame = PairingQRTarget.frame(in: CGRect(origin: .zero, size: size))
                                context.stroke(Path(roundedRect: frame, cornerRadius: 12),
                                               with: .color(Color(red: 0.8, green: 1, blue: 0.35)), lineWidth: 3)
                            }.shadow(color: .black, radius: 3).allowsHitTesting(false).accessibilityHidden(true)
                        }
                        .overlay(alignment: .bottom) {
                            Text(scanHint).font(.callout.weight(.medium)).multilineTextAlignment(.center)
                                .foregroundStyle(.white).padding(12).background(.black.opacity(0.75), in: Capsule())
                                .padding(16).allowsHitTesting(false)
                        }
                        .navigationTitle("Scan forbindelseskode")
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Luk") { scanning = false } }
                            ToolbarItem(placement: .primaryAction) {
                                Button(torchOn ? "Sluk lommelygten" : "Tænd lommelygten",
                                       systemImage: torchOn ? "flashlight.on.fill" : "flashlight.off.fill") {
                                    torchOn.toggle()
                                }.disabled(!torchReady)
                            }
                        }
                        .onDisappear { torchOn = false; torchReady = false; scanHint = PairingQRTarget.Selection.searching.hint }
                }
            }
            .toolbar {
                if let close { Button("Luk", action: close).disabled(connecting || pinging) }
            }
        }
    }

    private var loginHeading: some View {
        let verified = model.connected && !model.isDemo && testedQRAddress == model.address
        return VStack(spacing: FadedSpacing.s) {
            HStack(spacing: 8) {
                Image(systemName: "iphone")
                HStack(spacing: 4) {
                    Capsule().frame(width: 14, height: 2)
                    Image(systemName: verified ? "checkmark.circle.fill" : manualExpanded ? "keyboard" : "qrcode")
                        .foregroundStyle(palette.isNormal ? palette.lime : palette.iris)
                    Capsule().frame(width: 14, height: 2)
                }
                .font(.body)
                Image(systemName: "desktopcomputer")
            }
            .font(.title2.weight(.medium))
            .foregroundStyle(palette.iris)
            .padding(.horizontal, 15).padding(.vertical, 9)
            .background(palette.isNormal ? palette.raised : palette.card, in: Capsule())
            .overlay { Capsule().strokeBorder(palette.border) }
            .accessibilityHidden(true)
            Text("Forbind til din PC")
                .font(palette.theme == .day ? .system(.title2, design: .serif, weight: .semibold) : FadedTypography.title)
                .foregroundStyle(palette.text)
                .accessibilityAddTraits(.isHeader)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, FadedSpacing.s)
    }

    private var manualShortcut: some View {
        Button {
            manualExpanded = true
        } label: {
            FadedCard(size: .compact) {
                HStack(spacing: FadedSpacing.m) {
                    Image(systemName: "keyboard")
                        .foregroundStyle(palette.iris)
                        .accessibilityHidden(true)
                    Text("Indtast IP og token manuelt")
                        .font(FadedTypography.action)
                        .foregroundStyle(palette.text)
                    Spacer(minLength: FadedSpacing.xs)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
            }
        }
        .buttonStyle(.plain)
        .disabled(connectionBusy)
        .opacity(connectionBusy ? 0.55 : 1)
    }

    private var connectionBusy: Bool {
        pinging || connecting || model.busy || model.refreshing || model.checkingVideoOutbox ||
            model.mediaLoading || !model.cancelling.isEmpty
    }

    private var manualAddressEmpty: Bool { address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var pingHasAddress: Bool { !manualAddressEmpty || (!manualExpanded && scannedPairing != nil) }

    private var qrSection: some View {
        FadedCard(size: .hero) {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionHeader("QR fra din PC", detail: "Åbn forbindelseskoden på din PC, og scan den her.")
                qrStages
                if let pairing = scannedPairing {
                    FadedDetailText("Bekræft forbindelsen til \(pairing.address).")
                    FadedPrimaryButton(connecting ? "Tester forbindelsen…" : "Test og forbind", icon: "network") {
                        Task { await connect(pairing) }
                    }
                    FadedSecondaryButton("Scan en anden QR-kode", icon: "qrcode.viewfinder") { scanQR() }
                } else {
                    Button { scanQR() } label: {
                        MuseChoice(title: "Scan QR-koden på PC’en", icon: "desktopcomputer", height: 105)
                    }.buttonStyle(MusePress())
                }
                if let qrError {
                    pairingError(qrError)
                } else if model.refreshing && !connecting {
                    ProgressView("Kontrollerer den gemte forbindelse…")
                } else if !attemptedConnection, let error = model.errorTitle {
                    FadedDetailText(error)
                }
            }
        }
        .disabled(connectionBusy)
    }

    private var qrStages: some View {
        let verified = model.connected && !model.isDemo && testedQRAddress == model.address
        let scanned = scannedPairing != nil || verified
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: FadedSpacing.xs) { qrStageBadges(scanned: scanned, verified: verified) }
            VStack(alignment: .leading, spacing: FadedSpacing.xs) { qrStageBadges(scanned: scanned, verified: verified) }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func qrStageBadges(scanned: Bool, verified: Bool) -> some View {
        FadedBadge(scanned ? "QR læst" : "1. Scan", tone: scanned ? .success : .info)
        FadedBadge(scanned ? "Adresse klar" : "2. Adresse", tone: scanned ? .success : .info)
        FadedBadge(verified ? "PC forbundet" : connecting ? "Tester PC" : "3. Test",
                   tone: verified ? .success : .info)
    }

    private var manualSection: some View {
        FadedCard(size: .hero) {
            VStack(alignment: .leading, spacing: FadedSpacing.section) {
                manualHeader
                manualFields
                Divider().overlay(palette.border)
                manualFooter
            }
        }.disabled(connectionBusy)
    }

    private var manualHeader: some View {
        let title = Text("Manuel forbindelse").font(FadedTypography.section).accessibilityAddTraits(.isHeader)
        let scan = Button("Scan QR", systemImage: "qrcode.viewfinder") {
            manualExpanded = false
            scanQR()
        }.frame(minHeight: 44)
        return VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: FadedSpacing.s) {
                    title.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: FadedSpacing.s)
                    scan.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 0) {
                    title
                    scan
                }
            }
            FadedDetailText("Brug IP-adressen og tokenet fra FadedAI på din PC.")
        }
    }

    private var manualFields: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.section) {
            Picker("Forbindelse", selection: Binding(get: { profile }, set: { selection in
                profile = selection
                address = model.savedAddresses[selection] ?? ""
                token = ""
                manualError = nil
                pingNotice = nil
            })) {
                Text("Hjem").tag(ConnectionProfile.home)
                Text("Tailscale").tag(ConnectionProfile.tailscale)
            }.pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                FadedFieldLabel("PC’ens IP-adresse")
                TextField("PC’ens IP-adresse", text: $address)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .padding(.horizontal, FadedSpacing.m).frame(minHeight: 46)
                    .background(manualFieldSurface)
                    .onChange(of: address) { _, _ in manualError = nil; pingNotice = nil }
                if let error = manualError, error.field == .address { pairingError(error.text) }
            }
            VStack(alignment: .leading, spacing: FadedSpacing.xs) {
                FadedFieldLabel("Token fra PC’en")
                SecureField("Token fra PC’en", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, FadedSpacing.m).frame(minHeight: 46)
                    .background(manualFieldSurface)
                    .onChange(of: token) { _, _ in manualError = nil }
                if let error = manualError, error.field == .token {
                    pairingError(error.text)
                } else if let saved = model.savedAddresses[profile],
                          saved == address.trimmingCharacters(in: .whitespacesAndNewlines) {
                    FadedDetailText("Lad tokenfeltet stå tomt for at bruge den gemte adgang.")
                }
            }
        }
    }

    private var manualFieldSurface: some View {
        let shape = RoundedRectangle(cornerRadius: FadedRadius.medium)
        return shape.fill(palette.background).overlay { shape.strokeBorder(palette.border) }
    }

    private var manualFooter: some View {
        VStack(alignment: .leading, spacing: FadedSpacing.xs) {
            FadedPrimaryButton(connecting ? "Tester forbindelsen…" : "Test og forbind", icon: "network") {
                Task { await connect() }
            }.disabled(manualAddressEmpty)
            if manualAddressEmpty { FadedDetailText("Indtast IP-adressen, der vises på din PC.") }
            if let error = manualError, error.field == .connection { pairingError(error.text) }
        }
    }

    private var phoneSection: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: FadedSpacing.s) {
                FadedSectionLabel("På telefonen")
                Button(action: openLocalChat) {
                    MuseControlLabel(title: "Åbn chat på iPhone", icon: "iphone")
                }.buttonStyle(MusePress())
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: FadedSpacing.s) { phoneShortcuts }
                    VStack(alignment: .leading, spacing: FadedSpacing.s) { phoneShortcuts }
                }
            }
        }
    }

    @ViewBuilder private var phoneShortcuts: some View {
        Button("Privat Studio", action: openLocalStudio).frame(minHeight: 44)
        Button("Mine bots", action: openLocalBots).frame(minHeight: 44)
        Button("Prøv demo") { Task { await model.useDemo() } }.frame(minHeight: 44)
            .disabled(connecting || model.busy || model.refreshing)
    }

    private var diagnosticsSection: some View {
        FadedCard {
            DisclosureGroup(isExpanded: $diagnosticsExpanded) {
                VStack(alignment: .leading, spacing: FadedSpacing.s) {
                    FadedSecondaryButton(pinging ? "Tester PC…" : "Tjek forbindelsen til PC", icon: "network") {
                        Task { await ping() }
                    }.disabled(connectionBusy || !pingHasAddress)
                    if let pingNotice { FadedDetailText(pingNotice) }
                    if !pingHasAddress {
                        FadedDetailText("Indtast IP-adressen, eller scan QR-koden, før du tester.")
                    }
                    if close == nil {
                        ResourceMonitor()
                        Button("Eksportér fejllog", action: exportDiagnostics).frame(minHeight: 44)
                    }
                }.padding(.top, FadedSpacing.s)
            } label: {
                MuseControlLabel(title: "Fejlfinding", icon: "stethoscope")
            }
        }
    }

    private func pairingError(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.footnote).foregroundStyle(palette.coralText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func scanQR() {
        Task {
            if await AVCaptureDevice.requestAccess(for: .video) { scanning = true }
            else { qrError = "Giv FadedAI adgang til kameraet i iOS-indstillinger." }
        }
    }

    private func finishScan(_ result: Result<String, Error>) {
        scanning = false
        scannedPairing = nil
        testedQRAddress = nil
        qrError = nil
        pingNotice = nil
        do {
            scannedPairing = try PairingQRSession.accept(result.get())
            manualExpanded = false
            if haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        } catch {
            AppDiagnostics.record(error)
            if case .pairingExpired? = error as? APIError {
                qrError = APIError.pairingExpired.title
            } else if case .replay? = error as? PairingQRSession.Failure {
                qrError = "QR-koden er allerede scannet. Lav en ny kode på PC’en."
            } else {
                qrError = "QR-koden er ikke en gyldig FadedAI-forbindelse."
            }
        }
    }

    private func connect(_ pairing: PairingQRCode? = nil) async {
        guard !connectionBusy else { return }
        attemptedConnection = true
        if let expiresAt = pairing?.expiresAt, expiresAt <= .now {
            scannedPairing = nil
            qrError = APIError.pairingExpired.title
            return
        }
        connecting = true
        defer { connecting = false }
        let server: Server
        do { server = try Server(pairing?.address ?? address) }
        catch {
            AppDiagnostics.record(error)
            let title = AppErrorPresentation(error).title
            if pairing != nil { qrError = title }
            else { manualError = (.address, title) }
            return
        }
        if pairing != nil { qrError = nil }
        else {
            manualError = nil
            guard server.profile == profile else {
                manualError = (.address, "Vælg Hjem eller Tailscale, så det passer til IP-adressen.")
                return
            }
        }
        await model.saveProfile(server.profile, address: server.address, token: pairing?.token ?? token,
                                pairingExpiresAt: pairing?.expiresAt)
        guard !Task.isCancelled else { return }
        if let error = model.errorTitle {
            if pairing != nil {
                if case .pairingExpired? = model.error { scannedPairing = nil }
                qrError = error
            } else {
                switch model.error {
                case .token?, .http(401, _)?: manualError = (.token, error)
                default: manualError = (.connection, error)
                }
            }
            return
        }
        if model.connected, !model.isDemo, model.address == server.address {
            if pairing != nil { testedQRAddress = server.address }
            token = ""
            scannedPairing = nil
            close?()
        }
    }

    private func ping() async {
        guard !connectionBusy else { return }
        pinging = true
        pingNotice = nil
        defer { pinging = false }
        do {
            let pairing = manualExpanded ? nil : scannedPairing
            let server = try Server(pairing?.address ?? address)
            guard pairing != nil || server.profile == profile else {
                pingNotice = "Vælg Hjem eller Tailscale, så det passer til IP-adressen."
                return
            }
            let ms = try await Model.probe(server)
            pingNotice = "PC’en svarer · \(ms) ms. Tryk Test og forbind."
        } catch let error as APIError {
            AppDiagnostics.record(error)
            pingNotice = AppErrorPresentation(error).title
        } catch {
            AppDiagnostics.record(error)
            pingNotice = "PC’en svarer ikke. Tjek IP-adressen, Wi-Fi eller Tailscale."
        }
    }
}

private struct PairingQRScanner: UIViewRepresentable {
    @Binding var torchOn: Bool
    @Binding var torchReady: Bool
    @Binding var hint: String
    let finish: (Result<String, Error>) -> Void

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var captureLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        let queue = DispatchQueue(label: "dk.fadedai.pairing-camera")
        let finish: (Result<String, Error>) -> Void
        weak var preview: Preview?
        let hint: Binding<String>
        var torchStatus: (Bool, Bool, Bool) -> Void = { _, _, _ in }
        private var camera: AVCaptureDevice?
        private var delivered = false
        private var started = false

        init(hint: Binding<String>, finish: @escaping (Result<String, Error>) -> Void) {
            self.hint = hint
            self.finish = finish
        }

        func start() {
            queue.async {
                do {
                    guard !self.started else { return }
                    self.started = true
                    guard let camera = AVCaptureDevice.default(for: .video) else { throw APIError.input }
                    self.camera = camera
                    if camera.isFocusModeSupported(.continuousAutoFocus) {
                        do {
                            try camera.lockForConfiguration()
                            camera.focusMode = .continuousAutoFocus
                            camera.unlockForConfiguration()
                        } catch { AppDiagnostics.record(error) }
                    }
                    let input = try AVCaptureDeviceInput(device: camera)
                    let output = AVCaptureMetadataOutput()

                    self.session.beginConfiguration()
                    var configurationOpen = true
                    defer { if configurationOpen { self.session.commitConfiguration() } }
                    self.session.sessionPreset = .high
                    guard self.session.canAddInput(input) else { throw APIError.input }
                    self.session.addInput(input)
                    guard self.session.canAddOutput(output) else { throw APIError.input }
                    self.session.addOutput(output)
                    output.setMetadataObjectsDelegate(self, queue: .main)
                    self.session.commitConfiguration()
                    configurationOpen = false
                    guard output.availableMetadataObjectTypes.contains(.qr) else { throw APIError.input }
                    output.metadataObjectTypes = [.qr]
                    guard !self.session.isRunning else { return }
                    self.session.startRunning()
                    let available = camera.hasTorch && camera.isTorchAvailable
                    DispatchQueue.main.async { if !self.delivered { self.torchStatus(available, false, false) } }
                } catch {
                    if self.session.isRunning { self.session.stopRunning() }
                    AppDiagnostics.record(error)
                    DispatchQueue.main.async { self.deliver(.failure(error)) }
                }
            }
        }

        func cancel() {
            delivered = true
            stop()
        }

        func setTorch(_ on: Bool) {
            queue.async {
                guard self.session.isRunning, let camera = self.camera,
                      camera.hasTorch, camera.torchMode != (on ? .on : .off) else { return }
                do {
                    try camera.lockForConfiguration()
                    defer { camera.unlockForConfiguration() }
                    if on, camera.isTorchAvailable { try camera.setTorchModeOn(level: 0.5) }
                    else if camera.isTorchModeSupported(.off) { camera.torchMode = .off }
                } catch { AppDiagnostics.record(error) }
                let actual = camera.torchMode == .on
                let available = camera.isTorchAvailable
                DispatchQueue.main.async { if !self.delivered { self.torchStatus(available, actual, on) } }
            }
        }

        private func stop() {
            setTorch(false)
            queue.async { if self.session.isRunning { self.session.stopRunning() } }
        }

        private func deliver(_ result: Result<String, Error>) {
            guard !delivered else { return }
            delivered = true
            stop()
            finish(result)
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            // The capture output delivers its delegate callbacks on DispatchQueue.main.
            MainActor.assumeIsolated { readCodes(metadataObjects) }
        }

        @MainActor private func readCodes(_ metadataObjects: [AVMetadataObject]) {
            guard !delivered, let preview else { return }
            let layer = preview.captureLayer
            let codes: [(value: String, bounds: CGRect)] = metadataObjects.compactMap { object in
                guard let qr = object as? AVMetadataMachineReadableCodeObject, qr.type == .qr,
                      let value = qr.stringValue, let transformed = layer.transformedMetadataObject(for: qr) else { return nil }
                return (value, transformed.bounds)
            }
            let selection = PairingQRTarget.select(in: PairingQRTarget.frame(in: layer.bounds), from: codes)
            if case .match(let value) = selection { deliver(.success(value)) }
            else if hint.wrappedValue != selection.hint { hint.wrappedValue = selection.hint }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(hint: $hint, finish: finish) }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        context.coordinator.preview = view
        view.captureLayer.session = context.coordinator.session
        view.captureLayer.videoGravity = .resizeAspectFill
        context.coordinator.start()
        return view
    }

    func updateUIView(_ uiView: Preview, context: Context) {
        context.coordinator.torchStatus = { ready, on, requested in
            guard torchOn == requested else { return }
            if torchReady != ready { torchReady = ready }
            if torchOn != on { torchOn = on }
        }
        context.coordinator.setTorch(torchOn)
    }
    static func dismantleUIView(_ uiView: Preview, coordinator: Coordinator) { coordinator.cancel() }
}
