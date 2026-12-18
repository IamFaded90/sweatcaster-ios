#if canImport(UIKit)
import SwiftUI

@MainActor struct LabMemoryPanel: View {
    @ObservedObject private var metrics = LabMetrics.shared
    @State private var releasing = false
    @State private var message: String?
    var body: some View {
        Section {
            TimelineView(.periodic(from:Date(),by:2)) { _ in
                HStack(spacing:18) {
                    meter("Appen nu",LocalCompute.footprint().map { Int($0/1_048_576) })
                    meter("Ledigt råderum",Int(LocalCompute.headroom/1_048_576))
                }
            }
            if metrics.sampling { Label("Måler …",systemImage:"waveform.path.ecg").font(.caption) }
            ForEach(Array(metrics.rows.prefix(8).enumerated()),id:\.offset) { _,r in
                VStack(alignment:.leading,spacing:4) {
                    HStack {
                        Text(r.engine.name).font(.subheadline.bold())
                        Spacer()
                        Text(r.code.label).foregroundStyle(r.code == .ok ? Color.secondary : Color.orange)
                    }
                    Text("Før \(amount(r.beforeMiB)) · Top \(amount(r.peakMiB)) · Efter \(amount(r.afterMiB)) MiB")
                    Text("Mindst ledigt \(amount(r.lowestAvailableMiB)) MiB · \(r.milliseconds) ms")
                    if let first = r.firstTokenMS { Text("Første token efter \(first) ms") }
                    if r.warnings > 0 { Text("RAM-advarsler fra iOS · \(r.warnings)").foregroundStyle(.orange) }
                }.font(.caption.monospacedDigit()).padding(.vertical,4)
            }
            Button("Frigiv ledige modeller",systemImage:"memorychip") {
                guard !LabVoiceGate.busy, !releasing else { message = "Vent til beregningen er færdig."; return }
                releasing = true
                message = nil
                Task {
                    let span = metrics.begin(.release)
                    do {
                        try await LabVoiceGate.prepareForSelection()
                        metrics.end(span,.ok)
                        message = "Ledige modeller er frigivet. Dine downloads er bevaret."
                    } catch { metrics.end(span,.busy); message = "Prøv igen, når motoren er ledig." }
                    releasing = false
                }
            }.disabled(releasing || metrics.sampling)
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
        } header: {
            Text("RAM på iPhone")
        } footer: {
            Text("Hele appens forbrug i MiB. Toppen er den højeste stikprøve, normalt hver 0,2 sek. Korte udsving kan ligge højere. En streg betyder, at målingen mangler.")
        }
    }

    private func amount(_ value:Int?) -> String { value.map { String($0) } ?? "–" }
    private func meter(_ name:String,_ value:Int?) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(amount(value) + " MiB").font(.headline.monospacedDigit()).contentTransition(.numericText())
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

private extension LabObservation.Code {
    var label: String {
        switch self {
        case .ok: return "Gennemført"
        case .cancelled: return "Stoppet"
        case .failed: return "Fejl"
        case .memory: return "For lidt RAM"
        case .heat: return "For varm"
        case .pressure: return "RAM-advarsel"
        case .context: return "For lang tekst"
        case .unavailable: return "Utilgængelig"
        case .limit: return "Svargrænse"
        case .denied: return "Adgang afvist"
        case .busy: return "Optaget"
        }
    }
}
#endif
