import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
#if canImport(ArcadeZIPFoundation)
import ArcadeZIPFoundation
#else
import ZIPFoundation
#endif

/// Source-aware native loaders; no second model stack or server required.
enum StructuredDocumentLoader {
    struct Segment: Codable, Equatable, Sendable { let location: String; let text: String }
    enum Failure: LocalizedError {
        case format, size
        var errorDescription: String? { self == .format ? "Filen har et ugyldigt JSON- eller CSV-format. Kontrollér især citationstegn og kolonner." : "Del filen op i mindre dele med højst 24.000 tegn." }
    }
    static func load(_ data: Data, type: String) throws -> [Segment] {
        guard data.count <= 100_000, var text = String(data: data, encoding: .utf8), !text.contains("\0"), text.unicodeScalars.count <= 24_000 else { throw Failure.size }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let result: [Segment]
        if type == "csv" { result = try csv(text) }
        else if type == "json" { result = try json(Data(text.utf8)) }
        else { throw Failure.format }
        guard !result.isEmpty, result.reduce(0, { $0 + $1.text.unicodeScalars.count }) <= 24_000 else { throw Failure.size }
        return result
    }
    private static func csv(_ text: String) throws -> [Segment] {
        let chars = Array(text); var quoted = false, counts: [Character: Int] = [",":0,";":0,"\t":0]
        for char in chars { if char == "\"" { quoted.toggle() }; if !quoted { if char.isNewline { break }; if counts[char] != nil { counts[char, default: 0] += 1 } } }
        let separator: Character = [",", ";", "\t"].max { counts[$0, default: 0] < counts[$1, default: 0] } ?? ","
        var rows: [(number: Int, fields: [String])] = [], fields: [String] = [], field = "", closed = false, index = 0, record = 0
        quoted = false
        func pushField() throws { guard field.count <= 12_000, fields.count < 64 else { throw Failure.size }; fields.append(field); field = ""; closed = false }
        func pushRow() throws {
            try pushField(); record += 1
            if fields.contains(where: { !$0.isEmpty }) { rows.append((record, fields)) }
            fields = []; guard record <= 500 else { throw Failure.size }
        }
        while index < chars.count {
            let char = chars[index]
            if quoted {
                if char == "\"" {
                    if index + 1 < chars.count, chars[index + 1] == "\"" { field.append("\""); index += 1 }
                    else { quoted = false; closed = true }
                } else { field.append(char) }
            } else if char == separator { try pushField() }
            else if char.isNewline { try pushRow() }
            else if char == "\"" { guard field.isEmpty, !closed else { throw Failure.format }; quoted = true }
            else if closed { guard char == " " || char == "\t" else { throw Failure.format } }
            else { field.append(char) }
            index += 1
        }
        guard !quoted else { throw Failure.format }
        if !field.isEmpty || !fields.isEmpty || closed { try pushRow() }
        guard let first = rows.first else { throw Failure.format }
        let headers = first.fields
        var result = [Segment(location: "Række \(first.number) · kolonner", text: headers.enumerated().map { "Kolonne \($0.offset + 1): \($0.element)" }.joined(separator: "\n"))]
        for row in rows.dropFirst() {
            let values = row.fields.enumerated().map { column, value -> String in
                let header = headers.indices.contains(column) ? headers[column].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                return "\(header.isEmpty ? "Kolonne \(column + 1)" : header): \(value.isEmpty ? "(tom)" : value) [kolonne \(column + 1)]"
            }
            result.append(.init(location: "Række \(row.number)", text: values.joined(separator: "\n")))
        }
        return result
    }
    private static func json(_ data: Data) throws -> [Segment] {
        let value: Any
        do { value = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) } catch { throw Failure.format }
        var result: [Segment] = []
        func literal(_ value: Any) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
        }
        func child(_ path: String, _ key: String) throws -> String {
            guard key.count <= 200 else { throw Failure.size }
            return key.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil ? path + "." + key : path + "[" + (try literal(key)) + "]"
        }
        func walk(_ value: Any, path: String, depth: Int) throws {
            guard depth <= 16, path.count <= 800, result.count < 500 else { throw Failure.size }
            if let object = value as? [String: Any] {
                let leaves = object.keys.sorted().filter { !(object[$0] is [String: Any]) && !(object[$0] is [Any]) }
                if !leaves.isEmpty {
                    let lines = try leaves.map { key in "\(key): \(try literal(object[key]!))" }
                    result.append(.init(location: "JSON " + path, text: lines.joined(separator: "\n")))
                }
                for key in object.keys.sorted() where !leaves.contains(key) { try walk(object[key]!, path: child(path, key), depth: depth + 1) }
                if object.isEmpty { result.append(.init(location: "JSON " + path, text: "{}")) }
            } else if let array = value as? [Any] {
                if array.isEmpty { result.append(.init(location: "JSON " + path, text: "[]")) }
                for (index, item) in array.enumerated() { try walk(item, path: path + "[\(index)]", depth: depth + 1) }
            } else { result.append(.init(location: "JSON " + path, text: try literal(value))) }
        }
        try walk(value, path: "$", depth: 0); return result
    }
}

/// Reads only the content parts needed for citations. The archive is never unpacked to disk.
enum OfficeDocumentLoader {
    typealias Segment = StructuredDocumentLoader.Segment
    static let extensions = ["docx", "xlsx", "pptx"]
    static let fileLimit = 8_000_000
    private static let partLimit = 4_000_000
    private static let textLimit = 24_000

    enum Failure: LocalizedError {
        case invalid, oversized, empty

        var errorDescription: String? {
            switch self {
            case .invalid: "Office-filen kunne ikke læses. Gem den som en ulåst DOCX, XLSX eller PPTX, og vælg den igen."
            case .oversized: "Office-filen fylder for meget at læse. Del den op i mindre filer med højst 24.000 tegn og 30 dias eller ark."
            case .empty: "Filen indeholder ingen læsbar tekst eller gemte celleværdier."
            }
        }
    }

    final class Progress {
        struct Part: Codable {
            let path: String
            let segments: [Segment]
        }

        static let byteLimit = 200_000
        private let persist: (Data) throws -> Void
        private var previous: [Part]
        private var accepted: [Part] = []
        private var count = 0
        private var characters = 0

        init(saved: Data?, persist: @escaping (Data) throws -> Void) {
            self.persist = persist
            if let saved, saved.count <= Self.byteLimit,
               let parts = try? JSONDecoder().decode([Part].self, from: saved), parts.count <= 30 {
                let segments = parts.flatMap(\.segments)
                previous = segments.count <= 100 && segments.reduce(0, { $0 + $1.text.unicodeScalars.count }) <= OfficeDocumentLoader.textLimit
                    ? parts : []
            } else { previous = [] }
        }

        fileprivate func part(_ path: String, onReuse: () throws -> Void,
                              read: () throws -> [Segment]) throws -> [Segment] {
            try Task.checkCancellation()
            let offset = accepted.count
            let reused = previous.indices.contains(offset) && previous[offset].path == path
            let result: [Segment]
            if reused {
                try onReuse()
                result = previous[offset].segments
            } else {
                previous = []
                result = try read()
            }
            try Task.checkCancellation()
            let text = result.reduce(0) { $0 + $1.text.unicodeScalars.count }
            guard count + result.count <= 100, characters + text <= OfficeDocumentLoader.textLimit else { throw Failure.oversized }
            let next = accepted + [Part(path: path, segments: result)]
            if !reused {
                let encoded = try JSONEncoder().encode(next)
                if encoded.count <= Self.byteLimit { try persist(encoded) }
            }
            accepted = next
            count += result.count
            characters += text
            return result
        }
    }

    static func load(_ bytes: Data, type: String, progress: Progress? = nil) throws -> [Segment] {
        guard bytes.count <= fileLimit else { throw Failure.oversized }
        do {
            let package = try Parts(bytes)
            let output: [Segment]
            switch type {
            case "docx":
                output = try readPart("word/document.xml", in: package, progress: progress) { try word(package) }
            case "xlsx": output = try workbook(package, progress: progress)
            case "pptx": output = try presentation(package, progress: progress)
            default: throw Failure.invalid
            }
            guard !output.isEmpty else { throw Failure.empty }
            guard output.count <= 100, output.reduce(0, { $0 + $1.text.unicodeScalars.count }) <= textLimit else {
                throw Failure.oversized
            }
            return output
        } catch is CancellationError { throw CancellationError() }
        catch let failure as Failure { throw failure }
        catch { throw Failure.invalid }
    }

    private static func readPart(_ path: String, in package: Parts, progress: Progress?,
                                 read: () throws -> [Segment]) throws -> [Segment] {
        guard let progress else { return try read() }
        return try progress.part(path, onReuse: { try package.chargeReusedPart(path) }, read: read)
    }

    private final class Parts {
        let archive: Archive
        let entries: [String: Entry]
        private var remaining = 16_000_000

        init(_ bytes: Data) throws {
            let archive = try Archive(data: bytes, accessMode: .read, pathEncoding: nil)
            var files: [String: Entry] = [:]
            for (index, entry) in archive.enumerated() {
                try Task.checkCancellation()
                guard index < 1_024 else { throw Failure.oversized }
                guard entry.type == .file else { continue }
                guard files.updateValue(entry, forKey: entry.path) == nil else { throw Failure.invalid }
            }
            self.archive = archive
            entries = files
        }

        func chargeReusedPart(_ path: String) throws {
            guard let entry = entries[path], entry.uncompressedSize > 0 else { throw Failure.invalid }
            guard entry.uncompressedSize <= UInt64(min(partLimit, remaining)) else { throw Failure.oversized }
            remaining -= Int(entry.uncompressedSize)
        }

        func read(_ path: String) throws -> Data {
            try Task.checkCancellation()
            guard let entry = entries[path] else { throw Failure.invalid }
            let allowed = min(partLimit, remaining)
            guard entry.uncompressedSize > 0 else { throw Failure.invalid }
            guard entry.uncompressedSize <= UInt64(allowed) else { throw Failure.oversized }
            var output = Data()
            let crc = try archive.extract(entry, bufferSize: 32_768) { chunk in
                try Task.checkCancellation()
                guard chunk.count <= allowed - output.count else { throw Failure.oversized }
                output.append(chunk)
            }
            guard crc == entry.checksum, UInt64(output.count) == entry.uncompressedSize else { throw Failure.invalid }
            remaining -= output.count
            return output
        }
    }

    private static func word(_ package: Parts) throws -> [Segment] {
        let paragraphs = try paragraphs(in: package.read("word/document.xml"), scope: "body")
        var output: [Segment] = []
        var text = ""
        var first: Int?
        var last: Int?
        func appendGroup() {
            guard let start = first, let end = last else { return }
            let location = start == end ? "Afsnit \(start)" : "Afsnit \(start)–\(end)"
            output.append(.init(location: location, text: text))
        }
        for (index, paragraph) in paragraphs.enumerated() where !paragraph.isEmpty {
            let position = index + 1
            if !text.isEmpty, text.unicodeScalars.count + paragraph.unicodeScalars.count > 430 {
                appendGroup()
                text = ""
                first = nil
            }
            if first == nil { first = position }
            last = position
            text += text.isEmpty ? paragraph : "\n" + paragraph
        }
        appendGroup()
        return output
    }

    private static func presentation(_ package: Parts, progress: Progress?) throws -> [Segment] {
        let paths = try relationships(package.read("ppt/_rels/presentation.xml.rels"), root: "ppt", kind: "slide")
        var order: [String] = []
        try XML.walk(package.read("ppt/presentation.xml"), start: { stack, attributes in
            if stack.last == "sldId", stack.contains("sldIdLst"), let key = relationID(attributes) { order.append(key) }
            guard order.count <= 30 else { throw Failure.oversized }
        })
        return try order.enumerated().flatMap { index, id in
            guard let path = paths[id] else { throw Failure.invalid }
            return try readPart(path, in: package, progress: progress) {
                let text = try paragraphs(in: package.read(path), scope: "spTree").filter { !$0.isEmpty }.joined(separator: "\n")
                return text.isEmpty ? [] : [.init(location: "Dias \(index + 1)", text: text)]
            }
        }
    }

    private static func paragraphs(in data: Data, scope: String) throws -> [String] {
        var paragraphs: [String] = []
        var paragraph = ""
        var depth: Int?
        var total = 0
        try XML.walk(data, start: { stack, _ in
            if stack.last == "p", stack.contains(scope), depth == nil { depth = stack.count }
            if depth != nil {
                if stack.last == "tab" { paragraph += "\t" }
                if stack.last == "br" { paragraph += "\n" }
            }
        }, end: { stack in
            if stack.last == "p", stack.count == depth {
                let clean = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
                total += clean.unicodeScalars.count
                guard total <= textLimit, paragraphs.count < 2_000 else { throw Failure.oversized }
                paragraphs.append(clean)
                paragraph = ""
                depth = nil
            }
        }, text: { stack, chunk in
            if stack.last == "t", depth != nil { paragraph += chunk }
            guard paragraph.unicodeScalars.count <= textLimit else { throw Failure.oversized }
        })
        return paragraphs
    }

    private static func workbook(_ package: Parts, progress: Progress?) throws -> [Segment] {
        let rels = try package.read("xl/_rels/workbook.xml.rels")
        let paths = try relationships(rels, root: "xl", kind: "worksheet")
        let strings = try relationships(rels, root: "xl", kind: "sharedStrings")
        let stringsPath = strings.values.first ?? "xl/sharedStrings.xml"
        let values = try package.entries[stringsPath] == nil ? [] : sharedStrings(package.read(stringsPath))
        let styles = try relationships(rels, root: "xl", kind: "styles")
        let stylesPath = styles.values.first ?? "xl/styles.xml"
        let dateStyles = try package.entries[stylesPath] == nil ? [] : dateFormats(package.read(stylesPath))
        var sheets: [(name: String, key: String)] = []
        var date1904 = false
        try XML.walk(package.read("xl/workbook.xml"), start: { stack, attributes in
            if stack.last == "workbookPr" { date1904 = ["true", "1"].contains(attributes["date1904"] ?? "") }
            if stack.last == "sheet", stack.contains("sheets"), let name = attributes["name"], let key = relationID(attributes) {
                guard name.unicodeScalars.count <= 64 else { throw Failure.invalid }
                sheets.append((name, key))
            }
            guard sheets.count <= 30 else { throw Failure.oversized }
        })
        var output: [Segment] = []
        var total = 0
        for sheet in sheets {
            // Chart sheets have no cell data and are omitted.
            guard let path = paths[sheet.key] else { continue }
            let rows = try readPart(path, in: package, progress: progress) {
                try worksheet(package.read(path), name: sheet.name, values: values, dateStyles: dateStyles, date1904: date1904)
            }
            for row in rows {
                total += row.text.unicodeScalars.count
                guard total <= textLimit, output.count < 100 else { throw Failure.oversized }
                output.append(row)
            }
        }
        return output
    }

    private static func sharedStrings(_ data: Data) throws -> [String] {
        var result: [String] = []
        var text = ""
        try XML.walk(data, end: { stack in
            if stack.last == "si" {
                guard result.count < 20_000 else { throw Failure.oversized }
                result.append(text)
                text = ""
            }
        }, text: { stack, chunk in
            if stack.last == "t", stack.contains("si"), !stack.contains("rPh") { text += chunk }
            guard text.unicodeScalars.count <= textLimit else { throw Failure.oversized }
        })
        return result
    }

    private enum CellDateFormat {
        case date, dateTime

        func display(_ raw: String, uses1904: Bool) -> String? {
            guard let serial = Double(raw), serial.isFinite, (0...2_958_465).contains(serial) else { return nil }
            let integer = Int(serial)
            // Excel preserves the historical fictitious leap day at serial 60.
            guard uses1904 || integer != 60 else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
            let base = uses1904 ? DateComponents(year: 1904, month: 1, day: 1) :
                DateComponents(year: 1899, month: 12, day: integer > 60 ? 30 : 31)
            let day = calendar.date(from: base)?.addingTimeInterval(Double(integer) * 86_400)
            guard let day else { return nil }
            let date = calendar.dateComponents([.year, .month, .day], from: day)
            guard let y = date.year, (1...9999).contains(y), let m = date.month, let d = date.day else { return nil }
            let stamp = String(format: "%04d-%02d-%02d", y, m, d)
            if self == .dateTime {
                let minutes = min(1439, Int(((serial - Double(integer)) * 1440).rounded()))
                return stamp + String(format: " %02d:%02d", minutes / 60, minutes % 60)
            }
            return stamp
        }
    }

    private static func dateFormats(_ data: Data) throws -> [CellDateFormat?] {
        var custom: [Int: CellDateFormat] = [:]
        var xfs: [Int] = []
        try XML.walk(data, start: { stack, attributes in
            if stack.last == "numFmt", stack.contains("numFmts"),
               let id = attributes["numFmtId"].flatMap(Int.init),
               let code = attributes["formatCode"], code.count <= 250 {
                // Ignore quoted literals, escaping, conditions and locale annotations.
                let tokens = code.lowercased().replacingOccurrences(of: #""[^"]*"|\\.|\[[^\]]*\]"#,
                    with: "", options: .regularExpression)
                if tokens.contains("y") || tokens.contains("d") {
                    custom[id] = tokens.contains("h") || tokens.contains("s") ? .dateTime : .date
                }
            } else if stack.last == "xf", stack.contains("cellXfs") {
                guard xfs.count < 10_000 else { throw Failure.oversized }
                xfs.append(attributes["numFmtId"].flatMap(Int.init) ?? 0)
            }
        })
        return xfs.map { id in
            if (14...17).contains(id) { return .date }
            if id == 22 { return .dateTime }
            return custom[id]
        }
    }

    private struct Cell {
        let reference: String?
        let type: String
        let style: Int?
        var storedValue = ""
        var inlineText = ""
        var isFormula = false

        func text(lookup values: [String], dateStyles: [CellDateFormat?], date1904: Bool) throws -> String {
            switch type {
            case "inlineStr": return inlineText
            case "s":
                guard let index = Int(storedValue), values.indices.contains(index) else { throw Failure.invalid }
                return values[index]
            case "b": return storedValue == "1" ? "sand" : storedValue == "0" ? "falsk" : storedValue
            default:
                if storedValue.isEmpty, isFormula { return "[formel uden gemt resultat]" }
                if (type.isEmpty || type == "n"), let style, dateStyles.indices.contains(style),
                   let readable = dateStyles[style]?.display(storedValue, uses1904: date1904) { return readable }
                return storedValue
            }
        }
    }

    private static func worksheet(_ data: Data, name: String, values: [String],
                                  dateStyles: [CellDateFormat?], date1904: Bool) throws -> [Segment] {
        var output: [Segment] = []
        var total = 0
        var row = 0
        var column = 0
        var lines: [String] = []
        var rowLength = 0
        var cell: Cell?
        try XML.walk(data, start: { stack, attributes in
            switch stack.last {
            case "row" where stack.contains("sheetData"):
                row = attributes["r"].flatMap(Int.init) ?? (row + 1)
                guard (1...1_048_576).contains(row) else { throw Failure.invalid }
                column = 0
            case "c" where stack.contains("row"):
                column += 1
                guard column <= 16_384 else { throw Failure.oversized }
                let reference = attributes["r"]
                if let reference {
                    guard reference.count <= 12, reference.range(of: #"^[A-Z]{1,3}[1-9][0-9]{0,6}$"#, options: .regularExpression) != nil else {
                        throw Failure.invalid
                    }
                }
                cell = Cell(reference: reference, type: attributes["t"] ?? "", style: attributes["s"].flatMap(Int.init))
            case "f" where cell != nil: cell?.isFormula = true
            default: break
            }
        }, end: { stack in
            switch stack.last {
            case "c":
                guard let current = cell else { return }
                let text = try current.text(lookup: values, dateStyles: dateStyles, date1904: date1904)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    let label = current.reference ?? "kolonne \(column)"
                    let line = label + ": " + text
                    rowLength += line.unicodeScalars.count + 1
                    guard rowLength + total <= textLimit + 1 else { throw Failure.oversized }
                    lines.append(line)
                }
                cell = nil
            case "row" where !lines.isEmpty:
                total += rowLength - 1
                guard output.count < 100 else { throw Failure.oversized }
                output.append(.init(location: "Ark \(name) · række \(row)", text: lines.joined(separator: "\n")))
                lines = []
                rowLength = 0
            default: break
            }
        }, text: { stack, chunk in
            if stack.last == "v" { cell?.storedValue += chunk }
            if stack.last == "t", stack.contains("is"), !stack.contains("rPh") { cell?.inlineText += chunk }
            guard (cell?.storedValue.unicodeScalars.count ?? 0) <= textLimit,
                  (cell?.inlineText.unicodeScalars.count ?? 0) <= textLimit else { throw Failure.oversized }
        })
        return output
    }

    private static func relationID(_ attributes: [String: String]) -> String? {
        attributes.first(where: { $0.key.hasSuffix(":id") })?.value
    }

    private static func relationships(_ data: Data, root: String, kind: String) throws -> [String: String] {
        var result: [String: String] = [:]
        try XML.walk(data, start: { stack, attributes in
            guard stack.last == "Relationship", attributes["TargetMode"]?.lowercased() != "external",
                  attributes["Type"]?.hasSuffix("/" + kind) == true,
                  let id = attributes["Id"], let target = attributes["Target"]?.removingPercentEncoding else { return }
            let path = target.hasPrefix("/") ? String(target.dropFirst()) : root + "/" + target
            let elements = path.split(separator: "/", omittingEmptySubsequences: false)
            guard path.hasPrefix(root + "/"), path.hasSuffix(".xml"), path.count <= 220,
                  elements.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }),
                  path.range(of: #"^[A-Za-z0-9_.\-/]+$"#, options: .regularExpression) != nil,
                  result.updateValue(path, forKey: id) == nil else { throw Failure.invalid }
        })
        return result
    }

    private final class XML: NSObject, XMLParserDelegate {
        typealias Element = ([String], [String: String]) throws -> Void
        typealias End = ([String]) throws -> Void
        typealias Text = ([String], String) throws -> Void
        private let start: Element
        private let end: End
        private let text: Text
        private var stack: [String] = []
        private var events = 0
        private var failure: Error?

        private init(start: @escaping Element, end: @escaping End, text: @escaping Text) {
            self.start = start
            self.end = end
            self.text = text
        }

        static func walk(_ data: Data, start: @escaping Element = { _, _ in },
                         end: @escaping End = { _ in }, text: @escaping Text = { _, _ in }) throws {
            let utf16 = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
            let encoding: String.Encoding = utf16 ? .utf16 : data.starts(with: [0, 60]) ? .utf16BigEndian :
                data.starts(with: [60, 0]) ? .utf16LittleEndian : .utf8
            guard let source = String(data: data, encoding: encoding), !source.contains("\0"),
                  !source.contains("<!DOCTYPE"), !source.contains("<!ENTITY") else { throw Failure.invalid }
            let reader = XMLParser(data: data)
            let delegate = XML(start: start, end: end, text: text)
            reader.delegate = delegate
            reader.shouldResolveExternalEntities = false
            let parsed = reader.parse()
            if let failure = delegate.failure { throw failure }
            guard parsed, delegate.stack.isEmpty, delegate.events > 0 else { throw Failure.invalid }
        }

        private func handle(_ parser: XMLParser, perform: () throws -> Void) {
            guard failure == nil else { return }
            do {
                try Task.checkCancellation()
                try perform()
            } catch {
                failure = error
                parser.abortParsing()
            }
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String]) {
            handle(parser) {
                events += 1
                guard stack.count < 64, events <= 100_000 else { throw Failure.oversized }
                stack.append(name.split(separator: ":").last.map(String.init) ?? name)
                try start(stack, attributes)
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            handle(parser) {
                guard !stack.isEmpty else { throw Failure.invalid }
                try end(stack)
                stack.removeLast()
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            handle(parser) { try text(stack, string) }
        }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            if let content = String(data: data, encoding: .utf8) { self.parser(parser, foundCharacters: content) }
        }
    }
}
