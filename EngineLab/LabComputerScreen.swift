#if canImport(UIKit)
import SwiftUI

struct LabComputerScreen: View {
    let owner: UUID
    let pc: LabComputerInvite
    @Environment(\.scenePhase) private var phase
    @State private var image: UIImage?
    @State private var status = ""
    @State private var entry = ""
    @State private var live = true
    @State private var sending = false
    @State private var action: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 16) {
            Toggle(pc.existing == nil ? "Vis live · kun denne bot" : "Vis live · samme skrivebord som i FadedAI", isOn: $live)
            if let image {
                Image(uiImage: image)
                    .resizable().scaledToFit()
                    .overlay {
                        GeometryReader { proxy in
                            Color.clear.contentShape(Rectangle()).onTapGesture { location in
                                guard live, proxy.size.width > 0, proxy.size.height > 0 else { return }
                                let x = Int(location.x * image.size.width / proxy.size.width)
                                let y = Int(location.y * image.size.height / proxy.size.height)
                                input("click", ["x":x, "y":y])
                            }
                        }
                    }
                    .accessibilityLabel("Skrivebord i Docker")
            } else if live { ProgressView() }
            if !status.isEmpty { Text(status).font(.footnote) }
            Spacer()
            HStack {
                TextField("Tekst til skrivebordet", text: $entry).textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Indsæt") { input("text", ["text":entry]) }.disabled(entry.isEmpty)
            }
            HStack {
                Button("Enter") { input("key", ["text":"enter"]) }
                Button("Tab") { input("key", ["text":"tab"]) }
                Button("Esc") { input("key", ["text":"escape"]) }
                Spacer()
                Button("Op") { scroll(3) }
                Button("Ned") { scroll(-3) }
            }
        }
        .padding()
        .disabled(sending)
        .navigationTitle("Skrivebord")
        .task(id: live && phase == .active) {
            guard live && phase == .active else { image = nil; return }
            while !Task.isCancelled {
                do {
                    let result = try await LabComputerPairing.request(pc, owner: owner, action: "screen")
                    guard let text = result["image"] as? String, let data = Data(base64Encoded: text),
                          let frame = UIImage(data: data) else { throw DirectError.invalid }
                    try Task.checkCancellation()
                    image = frame
                    status = ""
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    if !Task.isCancelled {
                        status = error.localizedDescription
                        live = false
                    }
                    return
                }
            }
        }
        .onDisappear { action?.cancel(); image = nil; entry = "" }
    }

    private func scroll(_ amount: Int) {
        guard let image else { return }
        input("scroll", ["x":Int(image.size.width / 2), "y":Int(image.size.height / 2), "dy":amount])
    }

    private func input(_ key: String, _ fields: [String:Any]) {
        guard live, image != nil, !sending else { return }
        sending = true
        action = Task {
            defer { sending = false }
            do {
                _ = try await LabComputerPairing.request(pc, owner: owner, action: key, fields: fields)
                if key == "text" { entry = "" }
            } catch { status = error.localizedDescription; live = false }
        }
    }
}
#endif
