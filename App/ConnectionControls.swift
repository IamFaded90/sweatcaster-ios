import SwiftUI

// Adapted from Kilde/SwiftUI/ServiceConnection.swift. Use the existing palette,
// provider-specific management screens and real evidence instead of a key flag.
struct ServiceConnection: View {
    let service: PhoneConnection
    let evidence: PhoneConnection.Evidence
    let configured: Bool
    var account: String?
    var busy = false
    @Environment(\.fadedPalette) private var palette

    private var status: (String, String, Color) {
        if busy { return ("Tjekker…", "clock", palette.cyan) }
        switch evidence.state(configured: configured, now: Date()) {
        case .absent: return ("Tilføj", "plus.circle", palette.cyan)
        case .stored: return ("Nøgle gemt", "key", palette.secondary)
        case .checked:
            let used = evidence.used.map { $0 >= (evidence.checked ?? .distantPast) } ?? false
            return (used ? "Svar modtaget" : service.proof, "checkmark.circle.fill", palette.green)
        case .retry: return ("Tjek mislykkedes", "exclamationmark.triangle", palette.warning)
        case .review: return ("Tjek igen", "clock", palette.iris)
        }
    }

    var body: some View {
        let state = status
        HStack(spacing: 12) {
            Image(systemName: service == .composio ? "link" : "cloud")
                .font(.headline).foregroundStyle(palette.iris)
                .frame(width: 40, height: 40)
                .background(palette.iris.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(service.rawValue).font(.headline)
                if let account, !account.isEmpty {
                    Text("•••• \(account)").font(.caption.monospaced()).privacySensitive()
                        .accessibilityLabel("Nøglen ender på \(account)")
                }
                Text(service.purpose).font(.subheadline).foregroundStyle(palette.secondary)
                Label(state.0, systemImage: state.1)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(state.2)
            }
            Spacer(minLength: 0)
            if busy { ProgressView().accessibilityLabel("Arbejder") }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

struct RemoveConnectionButton: View {
    let service: PhoneConnection
    let disconnect: () -> Void
    @State private var confirming = false
    var body: some View {
        Button("Fjern \(service.rawValue) fra iPhone", role: .destructive) { confirming = true }
            .confirmationDialog("Fjern \(service.rawValue) fra denne iPhone?",
                                isPresented: $confirming, titleVisibility: .visible) {
                Button("Fjern forbindelse", role: .destructive, action: disconnect)
                Button("Annuller", role: .cancel) {}
            } message: {
                Text(service == .composio
                     ? "Fjerner nøglen, lokal status, AI’ernes Gmail-læseadgang i iPhone-opgaver og tilladelsen til betalt søgning. Konto, PC, særskilte opfølgninger og gemte svar bevares."
                     : "Nøglen og forbindelsens lokale status fjernes. Kontoen, tilladelser hos udbyderen, PC’en og dine gemte svar bevares. Du kan forbinde igen med en nøgle.")
            }
    }
}

/// Trin i tilknytningen af en konto. Første trin har indeks 0.
struct ConnectionSteps: View {
    let steps: [String]
    let current: Int
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(steps.indices, id: \.self) { index in
                let done = index < current
                let active = index == current
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(active ? palette.iris : palette.inputFill)
                        if done { Image(systemName: "checkmark").foregroundStyle(palette.green) }
                        else { Text((index + 1).formatted()) }
                    }
                    .font(.caption.bold()).foregroundStyle(active ? palette.onIris : palette.text)
                    .frame(width: 32, height: 32)
                    Text(steps[index]).fontWeight(active ? .semibold : .regular)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Trin \(index + 1) af \(steps.count), \(steps[index])")
                .accessibilityValue(done ? "Gennemført" : active ? "Aktuelt trin" : "Kommende trin")
            }
        }
    }
}
