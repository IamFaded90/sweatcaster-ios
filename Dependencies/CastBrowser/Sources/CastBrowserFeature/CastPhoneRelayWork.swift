import Foundation
import GoogleCast

extension CastAppModel {
    var isCurrentPhoneRelay: Bool {
        guard transferMeter != nil, sentAttempt == attemptID, confirmedMediaRoute == .phone,
              let info = GCKCastContext.sharedInstance().sessionManager.currentCastSession?.remoteMediaClient?.mediaStatus?.mediaInformation,
              let tags = info.customData as? [String: String] else { return false }
        return tags["fadedaiAttempt"] == attemptID.uuidString
    }

    var relayMessage: String? {
        guard isCurrentPhoneRelay else { return nil }
        if transferID == nil, let reason = FadedBackgroundWork.restriction(for: .film) {
            return reason + " Hold skærmen tændt, mens filmen går via iPhone."
        }
        switch transferState {
        case .running: return "Baggrundstilstand er aktiv. Du kan prøve at låse skærmen. Bliv på samme Wi-Fi. iOS kan afbryde overførslen."
        case .requesting: return "Venter på iOS. Hold skærmen tændt lidt endnu."
        case .unavailable: return "iOS gav ikke baggrundstid. Hold FadedAI åben, eller vælg Direkte, næste gang du starter filmen."
        case .expired: return "Baggrundstiden er stoppet. Hold FadedAI åben for at fortsætte via telefonen."
        case .finished, nil:
            if transferPercent == nil { return "Venter på en målbar overførsel. Hold skærmen tændt, hvis filmen ingen kendt længde har." }
            if transferPercent == 100 { return "Videodata er overført. Hold appen åben, hvis du vil spole." }
            return "Filmen går via iPhone. Start baggrundstilstand, før du låser skærmen."
        }
    }

    func noteTransfer(_ event: CastTransferMeter.Event) {
        guard transferMeter?.receive(event) == true, let fraction = transferMeter?.fraction else { return }
        lastDelivery = ContinuousClock.now
        let percent = Int(fraction * 100)
        if transferPercent != percent { transferPercent = percent }
        if let transferID { FadedBackgroundWork.update(.film, id: transferID, fraction: fraction) }
    }

    /// Requires a tap during an already verified, measurable phone relay.
    func startRelayBackground() {
        guard !castInBackground, isCurrentPhoneRelay, canControlConfirmedPlayback, isPlaying,
              transferID == nil, let meter = transferMeter, meter.hasTransfer,
              meter.fraction > 0, meter.fraction < 1 else { return }
        let id = UUID()
        transferID = id
        FadedBackgroundWork.start(.film, id: id) { [weak self] state in
            guard let self, self.transferID == id else { return }
            self.transferState = state
            switch state {
            case .running: self.watchRelay(id)
            case .requesting: break
            case .expired, .finished, .unavailable:
                self.transferID = nil
                self.transferDeadline?.cancel()
                self.transferDeadline = nil
            }
        }
        FadedBackgroundWork.update(.film, id: id, fraction: meter.fraction)
    }

    private func watchRelay(_ id: UUID) {
        let start = ContinuousClock.now
        transferDeadline?.cancel()
        transferDeadline = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                guard let self, self.transferID == id else {
                    FadedBackgroundWork.finish(.film, id: id, success: false)
                    return
                }
                let last = max(start, self.lastDelivery ?? start)
                // No fabricated progress during a pause, network outage or abandoned Cast.
                if last.duration(to: .now) >= .seconds(150) {
                    let delivered = self.transferMeter?.fraction == 1
                    FadedBackgroundWork.finish(.film, id: id, success: delivered)
                    if !delivered { self.transferState = .expired }
                    return
                }
            }
        }
    }

    func endPhoneRelay(success: Bool = false) {
        guard transferMeter != nil || transferID != nil else { return }
        if let transferID { FadedBackgroundWork.finish(.film, id: transferID, success: success) }
        transferDeadline?.cancel()
        transferDeadline = nil
        transferID = nil
        transferState = nil
        transferMeter = nil
        lastDelivery = nil
        transferPercent = nil
        relayReceipt = nil
        PhoneStreamProxy.shared.stopRelay()
    }
}
