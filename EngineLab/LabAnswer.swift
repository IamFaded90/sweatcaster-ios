import Foundation

/// Deliberately small, local Markdown subset. Keep incomplete or ambiguous blocks as text.
/// Render only complete responses. No HTML, WebView, external fonts or image attachments.
enum LabAnswerPart: Equatable {
    case text(String)
    case heading(Int,String)
    case code(language:String,body:String)
    case table([[String]])

    static func parse(_ raw:String) -> [Self] {
        guard !raw.isEmpty, raw.utf8.count <= 120_000 else { return [.text(raw)] }
        // Split on Character rather than UTF-8 bytes. CRLF counts as one newline.
        let lines = raw.split(omittingEmptySubsequences:false,whereSeparator:\.isNewline).map(String.init)
        guard lines.count <= 2000 else { return [.text(raw)] }
        var result: [Self] = []
        var plain: [String] = []
        func flush() {
            if !plain.isEmpty {
                result.append(.text(plain.joined(separator:"\n")))
                plain.removeAll(keepingCapacity:true)
            }
        }
        var index = 0
        while index < lines.count {
            guard result.count < 150 else { return [.text(raw)] }
            let line = lines[index]
            let stripped = line.trimmingCharacters(in:.whitespaces)
            let marker = stripped.prefix(while:{ $0 == stripped.first })
            if marker.count >= 3, marker.first == "~" || marker.first == "\u{60}" {
                var end = index+1
                while end < lines.count {
                    let close = lines[end].trimmingCharacters(in:.whitespaces)
                    if close.hasPrefix(marker), close.allSatisfy({ $0 == marker.first }) { break }
                    end += 1
                }
                guard end < lines.count else {
                    plain.append(contentsOf:lines[index...])
                    break
                }
                flush()
                let label = stripped.dropFirst(marker.count).trimmingCharacters(in:.whitespaces)
                let body = lines[(index+1)..<end].joined(separator:"\n")
                result.append(.code(language:label,body:body))
                index = end+1
                continue
            }
            if marker.first == "#", marker.count <= 6, stripped.dropFirst(marker.count).first == " " {
                flush()
                result.append(.heading(marker.count,String(stripped.dropFirst(marker.count+1))))
                index += 1
                continue
            }
            if index+1 < lines.count, let header = cells(line), let divider = cells(lines[index+1]),
               header.count == divider.count, divider.allSatisfy(isDivider) {
                var rows = [header]
                var end = index+2
                while end < lines.count, let row = cells(lines[end]), row.count == header.count {
                    rows.append(row)
                    end += 1
                }
                // Refuse to discard surplus cells. Leave non-rectangular data intact.
                if rows.count > 1, rows.count <= 80,
                   end == lines.count || !lines[end].contains("|") {
                    flush()
                    result.append(.table(rows))
                    index = end
                    continue
                }
            }
            plain.append(line)
            index += 1
        }
        flush()
        return result
    }

    private static func cells(_ line:String) -> [String]? {
        guard line.contains("|"), !line.contains("\\|"), !line.contains("\u{60}") else { return nil }
        var row = line.trimmingCharacters(in:.whitespaces)[...]
        if row.first == "|" { row = row.dropFirst() }
        if row.last == "|" { row = row.dropLast() }
        let fields = row.split(separator:"|",maxSplits:10,omittingEmptySubsequences:false)
        guard (2...10).contains(fields.count) else { return nil }
        return fields.map { $0.trimmingCharacters(in:.whitespaces) }
    }

    private static func isDivider(_ field:String) -> Bool {
        var line = field[...]
        if line.first == ":" { line = line.dropFirst() }
        if line.last == ":" { line = line.dropLast() }
        return line.count >= 3 && line.allSatisfy { $0 == "-" }
    }
}

#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UIKit

struct LabAnswer: View, Equatable {
    let text: String
    var body: some View {
        let parts = LabAnswerPart.parse(text)
        VStack(alignment:.leading,spacing:10) {
            ForEach(parts.indices,id:\.self) { index in
                switch parts[index] {
                case let .text(value): inline(value)
                case let .heading(level,title):
                    inline(title).font(level <= 2 ? .title3.bold() : .headline).accessibilityAddTraits(.isHeader)
                case let .code(language,body): LabAnswerCode(language:language,source:body)
                case let .table(rows): table(rows)
                }
            }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
    }

    private func inline(_ value:String) -> Text {
        // Preserve the actual destination of untrusted links and never load remote media.
        guard value.utf8.count <= 16_384, !value.contains("!["), !value.contains("]("),
              !value.contains("<"), !value.contains("]:"), !value.contains("]["),
              let rich = try? AttributedString(markdown:value,options:.init(
                interpretedSyntax:.inlineOnlyPreservingWhitespace,failurePolicy:.throwError)),
              !rich.runs.contains(where:{ $0.link != nil }) else {
            return Text(verbatim:value)
        }
        return Text(rich)
    }

    private func table(_ rows:[[String]]) -> some View {
        ScrollView(.horizontal,showsIndicators:true) {
            Grid(alignment:.leading,horizontalSpacing:0,verticalSpacing:0) {
                ForEach(rows.indices,id:\.self) { i in
                    GridRow(alignment:.top) {
                        ForEach(rows[i].indices,id:\.self) { j in
                            inline(rows[i][j])
                                .font(i == 0 ? .subheadline.bold() : .subheadline)
                                .frame(minWidth:68,maxWidth:210,alignment:.leading)
                                .fixedSize(horizontal:false,vertical:true)
                                .padding(10)
                                .accessibilityLabel(Text(verbatim:i == 0 ? rows[i][j] : "\(rows[0][j]), \(rows[i][j])"))
                        }
                    }
                    .background(Color.primary.opacity(i == 0 ? 0.13 : (i.isMultiple(of:2) ? 0.06 : 0.025)))
                }
            }
            .padding(.bottom,5)
        }.clipShape(RoundedRectangle(cornerRadius:12))
    }
}

private struct LabAnswerCode: View {
    let language: String
    let source: String
    @State private var copied = false

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text(verbatim:language.isEmpty ? "Kode" : language)
                    .font(.caption.bold()).lineLimit(1)
                Spacer()
                Button {
                    UIPasteboard.general.setItems([["public.utf8-plain-text":source]],options:[.localOnly:true])
                    copied = true
                } label: {
                    Label(copied ? "Kopieret" : "Kopiér kode",systemImage:copied ? "checkmark" : "doc.on.doc")
                        .font(.caption).frame(minHeight:44)
                }.buttonStyle(.borderless)
            }.padding(.horizontal,12)
            Divider()
            ScrollView(.horizontal,showsIndicators:true) {
                Text(verbatim:source)
                    .font(.system(.footnote,design:.monospaced))
                    .fixedSize(horizontal:true,vertical:true)
                    .textSelection(.enabled).padding(12)
            }
        }
        .background(Color.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:12))
        .onChange(of:source) { _,_ in copied = false }
        .task(id:copied) {
            guard copied else { return }
            try? await Task.sleep(for:.seconds(2))
            if !Task.isCancelled { copied = false }
        }
    }
}
#endif

// Muse round 2. Presentation only. No tool or send callbacks.
struct LabReplyChoice: Codable, Equatable, Identifiable {
    var id = UUID()
    var question: String
    var options: [String]

    var isValid: Bool {
        options.count >= 2 && options.count <= 4 && options.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

extension LabReplyChoice {
    static func fromReply(_ text: String, id: UUID) -> Self? {
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        guard (3...5).contains(lines.count), let question = lines.first,
              question.hasSuffix("?"), question.count <= 240 else { return nil }
        var options: [String] = []
        for line in lines.dropFirst() {
            let prefix = "\(options.count + 1). "
            guard line.hasPrefix(prefix) else { return nil }
            let option = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            guard !option.isEmpty, option.count <= 100, !options.contains(option) else { return nil }
            options.append(option)
        }
        return Self(id: id, question: question, options: options)
    }
}
