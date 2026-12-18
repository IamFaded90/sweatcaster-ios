// PDFKit extraction adapted from Kilde/SwiftKilde/FadedAI/app/ios/PDFExtractorModule.swift.
// MIT © 2026 Mohammed Ali Chherawalla. Included in OffGridToolRouter-LICENSE.txt.
import Foundation
import PhoneAgentCore
#if canImport(PDFKit)
import PDFKit
#endif

enum LabPDF {
    // The text attachment budget applies to the whole PDF, including page labels.
    // Never pass a silently truncated or partially scanned document to the agent.
    static func text(pageCount: Int, page: (Int) -> String?) throws -> String {
        guard (1...128).contains(pageCount) else {
            throw PhoneAgentError.invalid("Vælg en PDF med 1–128 sider.")
        }
        var result = ""
        for index in 0..<pageCount {
            try Task.checkCancellation()
            guard let raw = page(index), raw.utf8.count <= 32_000 else {
                throw PhoneAgentError.invalid("Side \(index + 1) kunne ikke læses eller er for stor. Vælg et kortere uddrag.")
            }
            let content = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !content.isEmpty else {
                throw PhoneAgentError.invalid("Side \(index + 1) har ingen læsbar tekst. Vælg en PDF med markerbar tekst.")
            }
            result += (index == 0 ? "" : "\n\n") + "[Side \(index + 1)]\n" + content
            guard result.utf8.count <= 32_000 else {
                throw PhoneAgentError.invalid("PDF-teksten fylder over 32 KB. Vælg færre sider.")
            }
        }
        return result
    }

    #if canImport(PDFKit)
    static func read(_ file: URL) throws -> String {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard file.isFileURL, info.isRegularFile == true, info.isSymbolicLink != true,
              let bytes = info.fileSize, (1...32 * 1_048_576).contains(bytes),
              let document = PDFDocument(url: file) else {
            throw PhoneAgentError.invalid("Vælg en læsbar PDF på højst 32 MB.")
        }
        guard !document.isLocked, document.allowsCopying else {
            throw PhoneAgentError.invalid("PDF’en er låst eller tillader ikke kopiering af tekst.")
        }
        return try text(pageCount: document.pageCount) { index in
            autoreleasepool { document.page(at: index)?.string }
        }
    }
    #endif
}
