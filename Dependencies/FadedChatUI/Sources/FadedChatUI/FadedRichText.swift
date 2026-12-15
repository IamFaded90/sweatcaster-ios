import SwiftUI
import Textual

/// Shared block layout, tables and syntax highlighting for every chat surface.
public struct FadedRichText: View, Equatable {
    let text: String
    let privatePresentation: Bool
    let streaming: Bool
    public init(_ text: String, privatePresentation: Bool = false, streaming: Bool = false) {
        self.text = text; self.privatePresentation = privatePresentation
        self.streaming = streaming
    }
    public var body: some View {
        Group {
            if streaming {
                StreamingReply(text: text, privatePresentation: privatePresentation)
                    .id(privatePresentation)
            } else {
                // Render a final single document so global link definitions,
                // lists, tables and selection behave exactly as in history.
                MarkdownBlock(text: text, privatePresentation: privatePresentation).equatable()
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MarkdownBlock: View, Equatable {
    let text: String
    let privatePresentation: Bool
    var body: some View {
        if privatePresentation {
            content.textual.textSelection(.disabled)
        } else {
            content.textual.textSelection(.enabled)
        }
    }

    private var content: some View {
        StructuredText(text, parser: ChatMarkupParser(privatePresentation: privatePresentation))
            .textual.structuredTextStyle(.gitHub)
    }
}

/// One throttle per visible, actively growing reply. Incoming chunks replace
/// the pending value without restarting the timer or publishing a redraw.
@MainActor private final class MarkdownStreamState: ObservableObject {
    @Published private(set) var blocks: [StreamingMarkdown.Block] = []
    private var buffer = StreamingMarkdown()
    private var pending: String?
    private var timer: Task<Void, Never>?

    init(_ initial: String) {
        buffer.update(initial)
        blocks = buffer.blocks
    }

    func submit(_ text: String) {
        if text.utf8.count <= buffer.source.utf8.count {
            stop()
            guard !text.utf8.elementsEqual(buffer.source.utf8) else { return }
            buffer.update(text)
            blocks = buffer.blocks
            return
        }
        pending = text
        guard timer == nil else { return }
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(90)) }
            catch { return }
            guard let self, let text = self.pending else { return }
            self.timer = nil
            self.pending = nil
            self.buffer.update(text)
            self.blocks = self.buffer.blocks
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        pending = nil
    }
}

@MainActor private struct StreamingReply: View {
    let text: String
    let privatePresentation: Bool
    @StateObject private var stream: MarkdownStreamState

    init(text: String, privatePresentation: Bool) {
        self.text = text
        self.privatePresentation = privatePresentation
        _stream = StateObject(wrappedValue: MarkdownStreamState(text))
    }

    var body: some View {
        MarkdownBlocks(blocks: stream.blocks, privatePresentation: privatePresentation)
            .equatable()
            .onChange(of: text, initial: true) { _, value in stream.submit(value) }
            .onDisappear { stream.stop() }
    }
}

private struct MarkdownBlocks: View, Equatable {
    let blocks: [StreamingMarkdown.Block]
    let privatePresentation: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                MarkdownBlock(text: block.text, privatePresentation: privatePresentation).equatable()
            }
        }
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
