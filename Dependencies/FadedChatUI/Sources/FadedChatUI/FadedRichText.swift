import SwiftUI
import Textual

/// Shared block layout, tables and syntax highlighting for every chat surface.
public struct FadedRichText: View {
    let text: String
    let privatePresentation: Bool
    public init(_ text: String, privatePresentation: Bool = false) {
        self.text = text; self.privatePresentation = privatePresentation
    }
    public var body: some View {
        Group {
            if privatePresentation {
                content.textual.textSelection(.disabled)
            } else {
                content.textual.textSelection(.enabled)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var content: some View {
        StructuredText(text, parser: ChatMarkupParser(privatePresentation: privatePresentation))
            .textual.structuredTextStyle(.gitHub)
    }
}

/// Model text never starts image downloads. Explicit photo attachments use the app's own viewer.
@MainActor public struct ChatMarkupParser: MarkupParser {
    let privatePresentation: Bool
    public init(privatePresentation: Bool) { self.privatePresentation = privatePresentation }
    public func attributedString(for input: String) throws -> AttributedString {
        // Streaming can end mid-markup. Never replace a readable reply with an empty bubble.
        var value = (try? AttributedStringMarkdownParser(baseURL: nil).attributedString(for: input)) ?? AttributedString(input)
        value.imageURL = nil
        value.textual.emojiURL = nil
        value.textual.attachment = nil
        for run in Array(value.runs) {
            if let url = run.link, privatePresentation || !["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                value[run.range].link = nil
            }
        }
        return value
    }
}
