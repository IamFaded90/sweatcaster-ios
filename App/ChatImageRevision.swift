import SwiftUI
import UIKit

/// A deliberate selection, scoped to one conversation. Sending a message edits this image.
struct ChatImageSelection: Equatable, Sendable {
    let name: String
    let bytes: Data

    static func saved(_ name: String) throws -> Self {
        guard let file = StudioImageFiles.savedImage(name) else { throw CocoaError(.fileNoSuchFile) }
        let data = try LocalFileStore.readBytes(from: file, maximumBytes: 15_000_000)
        guard let bytes = StudioPhotoInput.downsample(data) else { throw CocoaError(.fileReadCorruptFile) }
        return .init(name: name, bytes: bytes)
    }
}

struct ChatImageSelectionBar: View {
    let selection: ChatImageSelection
    let location: ChatComputeLocation
    let remove: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            if let image = UIImage(data: selection.bytes) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 40, height: 40)
                    .clipped().clipShape(.rect(cornerRadius: 8)).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Ret det valgte billede").font(.subheadline.bold())
                Text(location == .cloud ? "Vælg iPhone eller PC til billedredigering." : "Ny version på \(location.rawValue) · originalen bevares")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Fjern billedvalg", systemImage: "xmark.circle", action: remove)
                .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
        }
    }
}

enum ChatImageRevision {
    @MainActor static func render(_ selection: ChatImageSelection, instruction: String, api: LiveAPI?) async throws -> Data {
        guard (1...1_000).contains(instruction.trimmingCharacters(in: .whitespacesAndNewlines).count) else {
            throw APIError.input
        }
        let result: Data
        if let api {
            guard selection.bytes.count <= 1_000_000 else { throw APIError.input }
            result = try await api.privateStudioImage(prompt: instruction, negative: "", reference: selection.bytes,
                mask: nil, strength: nil, seed: UInt32.random(in: 1...UInt32.max), engine: "flux2")
        } else {
            guard StudioImageModel.fluxKlein.isInstalled else { throw PhoneModelError.unavailable }
            let output = try await StudioImageGeneration.whileDeviceReady(model: .fluxKlein, protectBattery: true) {
                try await StudioImageGeneration.render(model: .fluxKlein, prompt: instruction,
                    seed: UInt32.random(in: 1...UInt32.max), source: selection.bytes, referenceMode: .edit)
            }
            guard let output else { throw PhoneModelError.emptyResponse }
            result = output
        }
        try Task.checkCancellation()
        guard UIImage(data: result) != nil else { throw PhoneModelError.emptyResponse }
        return result
    }
}

extension AgentPhoneChat {
    func selectImageForRevision(_ name: String) {
        guard running == nil, keepHistory else { return }
        do {
            imageRevision = try .saved(name)
            AssistantContextStore.shared.publish(.init(id: "image:" + name, kind: .image,
                title: "Valgt billede", fields: []))
            attachedPhoto = nil; nextDocument = nil; web = false; answerAsCard = false
            composerFocused = true; notice = "Beskriv ændringen, og tryk Send."
        } catch { notice = "Billedet kunne ikke åbnes. Originalen er ikke ændret." }
    }

    func reviseSelectedImage() {
        guard running == nil, keepHistory, let selection = imageRevision, !cleanDraft.isEmpty else { return }
        let instruction = cleanDraft, originalDraft = draft, pc = source == .pc
        guard instruction.count <= 1_000 else { notice = "Beskriv ændringen med højst 1.000 tegn."; return }
        guard !pc || api != nil else { notice = "Forbind PC’en, eller vælg iPhone."; return }
        guard pc || StudioImageModel.fluxKlein.isInstalled else {
            notice = "Hent FLUX.2 Klein under Lokale modeller → Billeder, eller vælg PC."; return
        }
        draft = ""; composerFocused = false; notice = "Laver en ny version af billedet…"
        running = Task { @MainActor in
            defer { running = nil; saveDraft() }
            var output: URL?
            do {
                let bytes = try await ChatImageRevision.render(selection, instruction: instruction, api: pc ? api : nil)
                try Task.checkCancellation()
                try StudioImageFiles.prepare(StudioImageFiles.library)
                let file = StudioImageFiles.destination(in: StudioImageFiles.library)
                output = file
                try bytes.write(to: file, options: .atomic)
                try AssistantMediaCheck.image(at: file)
                notice = "Ser før og efter igennem…"
                let visual = await AssistantVisualReview.image(bytes, before: selection.bytes, instruction: instruction, api: pc ? api : nil)
                let turn = PrivateChatTurn(prompt: instruction, reply: "Ny version klar. Originalen er bevaret.\n\n" + visual,
                    imageName: file.lastPathComponent, source: pc ? "PC" : "iPhone", botID: bot.id,
                    replyModelName: pc ? "FLUX.2" : StudioImageModel.fluxKlein.title, imageParentName: selection.name)
                if keepHistory {
                    try MigratedAppData.shared.saveRegularStudioTurns(MigratedAppData.shared.regularStudioTurns() + [turn])
                }
                turns.append(turn); imageRevision = nil; notice = nil
                AssistantContextStore.shared.publish(.init(id: "image:" + file.lastPathComponent, kind: .image,
                    title: "Ny billedversion", fields: []))
            } catch {
                if let output { try? StudioImageFiles.deleteSavedImage(output) }
                if draft.isEmpty { draft = originalDraft }
                notice = Task.isCancelled ? "Stoppet. Billedvalget og din tekst er bevaret."
                    : "Redigeringen mislykkedes: \(error.localizedDescription). Prøv igen; originalen er bevaret."
            }
        }
    }
}
