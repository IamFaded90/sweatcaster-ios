import Foundation
import SwiftUI

// Fn 23: Fejl som handlingsanvisning.
//
// AppErrorPresentation findes allerede med titel, detalje og rettelsesknap.
// Denne type tvinger de tre spørgsmål, enhver fejl skal svare på — hvad
// skete der, hvad betyder det for dig, hvad kan du gøre nu — mens tekniske
// detaljer kun findes i en frivillig fold-ud. De tre felter kan ikke
// efterlades tomme; typen kan ikke oprettes uden dem.

struct ClaudeGuidedError: Equatable {
    /// Hvad skete der — i brugerens sprog, uden tekniske navne.
    let whatHappened: String
    /// Hvad det betyder for brugeren (er noget gået tabt? er noget sendt?).
    let whatItMeans: String
    /// Hvad brugeren konkret kan gøre nu.
    let whatYouCanDo: String
    /// Tekniske detaljer til fold-ud. Vises aldrig som hovedtekst.
    var technicalDetail: String?

    init?(whatHappened: String, whatItMeans: String, whatYouCanDo: String, technicalDetail: String? = nil) {
        let trimmed = [whatHappened, whatItMeans, whatYouCanDo].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard trimmed.allSatisfy({ !$0.isEmpty }) else { return nil }
        self.whatHappened = trimmed[0]
        self.whatItMeans = trimmed[1]
        self.whatYouCanDo = trimmed[2]
        self.technicalDetail = technicalDetail
    }

    /// Adapter fra den eksisterende fejlpræsentation: titlen er hændelsen,
    /// rettelsesknappens titel er handlingen. Betydningen kan ikke udledes
    /// automatisk og skal angives af kalderen — derfor er den påkrævet her.
    static func from(_ presentation: AppErrorPresentation, meaning: String) -> ClaudeGuidedError? {
        ClaudeGuidedError(
            whatHappened: presentation.title,
            whatItMeans: meaning,
            whatYouCanDo: presentation.fixAction.title + ".",
            technicalDetail: presentation.detail)
    }

    // Hyppige, færdige formuleringer på dansk.

    static func connectionLost(technicalDetail: String? = nil) -> ClaudeGuidedError {
        ClaudeGuidedError(
            whatHappened: "Forbindelsen blev afbrudt.",
            whatItMeans: "Intet blev sendt eller ændret. Det, du havde skrevet, er bevaret.",
            whatYouCanDo: "Tjek forbindelsen, og prøv igen.",
            technicalDetail: technicalDetail)!
    }

    static func somethingWentWrong(technicalDetail: String? = nil) -> ClaudeGuidedError {
        ClaudeGuidedError(
            whatHappened: "Noget gik galt undervejs.",
            whatItMeans: "Opgaven blev ikke gennemført, og der er ikke ændret noget.",
            whatYouCanDo: "Prøv igen om et øjeblik. Bliver det ved, så genstart appen.",
            technicalDetail: technicalDetail)!
    }

    static func permissionMissing(what: String, technicalDetail: String? = nil) -> ClaudeGuidedError {
        ClaudeGuidedError(
            whatHappened: "Jeg mangler adgang til \(what).",
            whatItMeans: "Uden adgangen kan jeg ikke udføre handlingen, og jeg har ikke prøvet på andre måder.",
            whatYouCanDo: "Giv adgang i iPhone-indstillinger, og prøv igen.",
            technicalDetail: technicalDetail)!
    }
}

struct ClaudeGuidedErrorView: View {
    let error: ClaudeGuidedError
    var onAction: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(error.whatHappened, systemImage: "exclamationmark.triangle")
                .font(.headline)
            Text(error.whatItMeans).font(.callout)
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "hand.point.right")
                Text(error.whatYouCanDo).font(.callout)
            }
            if let onAction {
                Button(error.whatYouCanDo, systemImage: "arrow.clockwise") { onAction() }
                    .buttonStyle(.bordered)
            }
            if let technical = error.technicalDetail, !technical.isEmpty {
                MusePanel("Tekniske detaljer", icon: "terminal") {
                    Text(technical)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption)
            }
        }
        .padding(12)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
}
