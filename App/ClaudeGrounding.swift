import Foundation
import SwiftUI
import PhotosUI
import UIKit

// Fn 6: Semantisk pegning i fjernstyring (visual grounding).
//
// AgentRemoteDesktop viser allerede en markør på fjernskærmen og skelner
// klik/tekst på godkendelseskortet. Det, der mangler, er at finde målet ud
// fra dets navn. Dette lag er app-siden af det: et mål beskrevet med ord,
// kandidatmarkører på skærmbilledet og brugerens valg ved tvivl.
// Selve modellen, der finder kandidater i billedet, er specificeret til
// Codex. Indtil den findes, kan kandidater sættes manuelt ved tryk —
// markøren er ærligt markeret som manuelt sat, aldrig som model-fundet.
//
// F110 (Plan 8): Overlayet er nu koblet ind i fjernstyringens faktiske
// godkendelsesflow (AgentRemoteDesktop): Når et forslag har en position,
// vises markøren for præcis den position oven på den levende skærm, så
// brugeren godkender det, de kan se. Positionen regnes i det VISTE
// billede med korrekt skalering og sorte kanter (se
// ClaudeGroundingGeometry) — aldrig i rå billedkoordinater og aldrig
// over beholderens fulde flade.

// MARK: - Model

struct ClaudeGroundingCandidate: Codable, Equatable, Identifiable {
    var id = UUID()
    /// Normaliserede koordinater 0…1 i billedet.
    var x: Double
    var y: Double
    var label: String
    /// Model-sikkerhed 0…1, hvis kandidaten kommer fra en model.
    var confidence: Double?
    var source: Source

    enum Source: String, Codable { case model, manual, reported }

    var sourceTitle: String {
        switch source {
        case .model: return "Fundet af modellen"
        case .manual: return "Sat manuelt af dig"
        case .reported: return "Oplyst med handlingen"
        }
    }
}

struct ClaudeGroundingTarget: Codable, Equatable, Identifiable {
    var id = UUID()
    /// Målet med ord, fx "Send-knappen".
    var targetDescription: String
    var candidates: [ClaudeGroundingCandidate] = []
    var chosenCandidateID: UUID?

    var chosen: ClaudeGroundingCandidate? {
        candidates.first { $0.id == chosenCandidateID }
    }

    /// Godkendelsen må kun bindes til et valgt element — aldrig til et
    /// ubekræftet gæt. Uden valg er der intet at godkende.
    var isApprovable: Bool { chosen != nil }
}

// MARK: - Geometri: position i det viste billede

/// F110: Placering i det VISTE billede. Et billede, der vises skaleret
/// til at passe (scaledToFit / object-fit: contain), fylder sjældent hele
/// beholderen: Det centreres, og resten er sorte kanter. En markør må
/// derfor regnes mod det rektangel, billedet faktisk fylder — ellers
/// peger den forkert, så snart billedets og beholderens format ikke er
/// ens. Ren geometri uden tilstand, så den kan prøves isoleret.
enum ClaudeGroundingGeometry {
    /// Rektanglet, billedet faktisk fylder i beholderen.
    static func displayedImageRect(containerSize: CGSize, imageSize: CGSize) -> CGRect {
        guard containerSize.width > 0, containerSize.height > 0,
              imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scale = min(containerSize.width / imageSize.width, containerSize.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(x: (containerSize.width - width) / 2,
                      y: (containerSize.height - height) / 2,
                      width: width, height: height)
    }

    /// Normaliseret billedpunkt (0…1 i selve billedet) → punkt i
    /// beholderens koordinater, inden for det viste billede.
    static func point(forNormalizedX x: Double, y: Double, containerSize: CGSize, imageSize: CGSize) -> CGPoint {
        let rect = displayedImageRect(containerSize: containerSize, imageSize: imageSize)
        return CGPoint(x: rect.minX + CGFloat(x) * rect.width,
                       y: rect.minY + CGFloat(y) * rect.height)
    }

    /// Tryk i beholderen → normaliseret billedpunkt. nil, hvis trykket
    /// rammer de sorte kanter eller falder uden for billedet: Man kan
    /// ikke pege på noget, der ikke er i billedet.
    static func normalizedPoint(forTap tap: CGPoint, containerSize: CGSize, imageSize: CGSize) -> (x: Double, y: Double)? {
        let rect = displayedImageRect(containerSize: containerSize, imageSize: imageSize)
        guard rect.width > 0, rect.height > 0, rect.contains(tap) else { return nil }
        return (x: Double((tap.x - rect.minX) / rect.width),
                y: Double((tap.y - rect.minY) / rect.height))
    }
}

/// Selve markørikonet, delt af overlayet og det rene markørlag.
private func claudeGroundingMarkerIcon(isChosen: Bool) -> some View {
    Image(systemName: isChosen ? "largecircle.fill.circle" : "circle.dashed")
        .font(.title)
        .foregroundStyle(isChosen ? Color.green : Color.orange)
        .shadow(radius: 2)
        .frame(width: 44, height: 44)
        .contentShape(Circle())
}

/// Kun markørerne — ingen baggrund, ingen tekst, ingen trykflade.
/// Lægges oven på den levende fjernskærm i godkendelsesflowet, hvor
/// billedet kommer fra RemoteDesktopWebView: Markøren viser præcis den
/// position, forslaget er bundet til, regnet i det viste billede.
/// Laget er ren visning (allowsHitTesting false): Det kan ikke flytte
/// målet, og godkendelsen sker kun på godkendelseskortet. Vil brugeren
/// ramme et andet sted, annullerer de og trykker igen på skærmen.
struct ClaudeGroundingMarkerLayer: View {
    let target: ClaudeGroundingTarget
    /// Billedets pixelstørrelse (den viste skærms opløsning).
    let imageSize: CGSize

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                ForEach(target.candidates) { candidate in
                    let isChosen = target.chosenCandidateID == candidate.id
                    claudeGroundingMarkerIcon(isChosen: isChosen)
                        .position(ClaudeGroundingGeometry.point(
                            forNormalizedX: candidate.x, y: candidate.y,
                            containerSize: proxy.size, imageSize: imageSize))
                        .accessibilityHidden(true)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(target.chosen.map {
            "Mål på skærmen: \($0.label), ved position \(Int(($0.x * 100).rounded())) procent fra venstre, \(Int(($0.y * 100).rounded())) procent fra toppen"
        } ?? "Intet mål valgt på skærmen")
    }
}

// MARK: - Overlay

/// Skærmbillede med kandidatmarkører. Tryk på en markør vælger den;
/// tryk på billedet (i manuel tilstand) sætter en ny kandidat.
/// Markører og tryk regnes i det viste billede (ClaudeGroundingGeometry),
/// så sorte kanter aldrig kan rammes eller peges på.
struct ClaudeGroundingOverlayView: View {
    let image: Image
    /// Billedets pixelstørrelse — styrer både markørernes placering og
    /// beholderens format. Uden den kan placeringen ikke regnes ærligt.
    let imageSize: CGSize
    @Binding var target: ClaudeGroundingTarget
    var allowsManualPlacement = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Mål: \(target.targetDescription)").font(.headline)
            GeometryReader { proxy in
                ZStack {
                    image
                        .resizable()
                        .scaledToFit()
                    ForEach(target.candidates) { candidate in
                        let isChosen = target.chosenCandidateID == candidate.id
                        Button {
                            target.chosenCandidateID = candidate.id
                        } label: {
                            claudeGroundingMarkerIcon(isChosen: isChosen)
                        }
                        .position(ClaudeGroundingGeometry.point(
                            forNormalizedX: candidate.x, y: candidate.y,
                            containerSize: proxy.size, imageSize: imageSize))
                        .accessibilityLabel("\(candidate.label), \(candidate.sourceTitle)\(isChosen ? ", valgt" : "")")
                        .accessibilityHint(isChosen ? "Dette mål er valgt" : "Tryk for at vælge dette mål")
                    }
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { value in
                    guard allowsManualPlacement else { return }
                    // Tryk i de sorte kanter eller uden for billedet giver
                    // ingen kandidat (normalizedPoint returnerer nil).
                    guard let normalized = ClaudeGroundingGeometry.normalizedPoint(
                        forTap: value.location, containerSize: proxy.size, imageSize: imageSize) else { return }
                    // Et tryk præcis på en eksisterende markør håndteres af
                    // knappens eget tryk; nye manuelle kandidater sættes kun,
                    // når trykket ikke rammer en kandidat.
                    let threshold = 24.0
                    let hitsExisting = target.candidates.contains { candidate in
                        let point = ClaudeGroundingGeometry.point(
                            forNormalizedX: candidate.x, y: candidate.y,
                            containerSize: proxy.size, imageSize: imageSize)
                        return abs(point.x - value.location.x) < threshold && abs(point.y - value.location.y) < threshold
                    }
                    guard !hitsExisting else { return }
                    let candidate = ClaudeGroundingCandidate(
                        x: normalized.x, y: normalized.y,
                        label: target.targetDescription, confidence: nil, source: .manual)
                    target.candidates.append(candidate)
                    target.chosenCandidateID = candidate.id
                })
            }
            .aspectRatio(imageSize.width > 0 && imageSize.height > 0
                         ? imageSize.width / imageSize.height : 16.0 / 9.0, contentMode: .fit)

            if let chosen = target.chosen {
                Label("Valgt: \(chosen.label) — \(chosen.sourceTitle.lowercased()). Godkendelsen gælder dette element.",
                      systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            } else if target.candidates.isEmpty {
                Text(allowsManualPlacement
                     ? "Ingen kandidater endnu. Tryk på billedet for at sætte en markør selv — eller vent på, at modellen finder målet."
                     : "Ingen kandidater fundet. Handlingen kan ikke godkendes, før et mål er valgt.")
                    .font(.caption).foregroundStyle(.orange)
            } else {
                Text("Flere mulige mål. Vælg den rigtige markør — der gættes aldrig.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }
}

/// Selvstændig indgang: brugeren kan åbne et skærmbillede, beskrive målet
/// og sætte/vælge markører. I fjernstyringens godkendelsesflow bruges
/// ClaudeGroundingMarkerLayer (samme geometri og markører) oven på den
/// levende skærm; model-kandidater dér er fortsat Codex' del.
struct ClaudeGroundingDemoView: View {
    @State private var pickerItem: PhotosPickerItem?
    @State private var image: Image?
    /// Det valgte billedes pixelstørrelse — overlayets markører regnes
    /// mod den, så de lander i det viste billede og ikke i kanterne.
    @State private var imageSize: CGSize = .zero
    @State private var target = ClaudeGroundingTarget(targetDescription: "")

    var body: some View {
        List {
            Section("Sådan virker det") {
                Text("Ved fjernstyring skal du godkende det, du kan se — ikke et koordinattal. Her kan du prøve markørvisningen på et hvilket som helst skærmbillede: Beskriv målet, og sæt markører ved tryk. Når grounding-modellen er koblet på (Codex), kommer kandidaterne automatisk, og manuelle markører bruges kun ved tvivl.")
                    .font(.callout).foregroundStyle(.secondary)
            }.museRowSurface()
            Section("Skærmbillede og mål") {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(image == nil ? "Vælg et skærmbillede" : "Vælg et andet skærmbillede", systemImage: "photo")
                }
                TextField("Hvad skal der peges på? (fx Send-knappen)", text: $target.targetDescription)
            }.museRowSurface()
            if let image {
                Section {
                    ClaudeGroundingOverlayView(image: image, imageSize: imageSize, target: $target)
                }
            }
        }.musePageSurface()
        .navigationTitle("Peg på målet")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Kladden til målbeskrivelsen genoprettes ved Tilbage. Selve
            // billedet gemmes bevidst ikke — det skal vælges igen.
            if target.targetDescription.isEmpty {
                target.targetDescription = ClaudeDraftStore.value(for: "grounding.description")
            }
        }
        .onChange(of: target.targetDescription) { _, value in
            ClaudeDraftStore.set(value, for: "grounding.description")
        }
        .onChange(of: pickerItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let uiImage = UIImage(data: data) {
                    image = Image(uiImage: uiImage)
                    imageSize = uiImage.size
                    target.candidates = []
                    target.chosenCandidateID = nil
                }
            }
        }
    }
}
