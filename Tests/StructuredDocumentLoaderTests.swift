import XCTest
@testable import SweatCaster
#if canImport(ArcadeZIPFoundation)
import ArcadeZIPFoundation
#else
import ZIPFoundation
#endif

final class StructuredDocumentLoaderTests: XCTestCase {
    func testDanishSemicolonCSVPreservesDecimalCommaAndQuotedSeparators() throws {
        let text = "Navn;Beløb;Note\r\nLars;12,50;\"Rød; grøn\"\r\nEva;20,00;\"Hun sagde \"\"hej\"\"\""
        let rows = try StructuredDocumentLoader.load(Data(text.utf8), type: "csv")
        XCTAssertEqual(rows.count, 3); XCTAssertEqual(rows[1].location, "Række 2")
        XCTAssertTrue(rows[1].text.contains("12,50")); XCTAssertTrue(rows[1].text.contains("Rød; grøn")); XCTAssertTrue(rows[2].text.contains("Hun sagde \"hej\""))
    }
    func testQuotedNewlineDoesNotInventAnotherRecordAndBadQuotesFail() throws {
        let rows = try StructuredDocumentLoader.load(Data("name,note\na,\"line one\nline two\"\nb,plain".utf8), type: "csv")
        XCTAssertEqual(rows.count, 3); XCTAssertTrue(rows[1].text.contains("line one\nline two"))
        XCTAssertThrowsError(try StructuredDocumentLoader.load(Data("a,b\n1,\"unterminated".utf8), type: "csv"))
        XCTAssertThrowsError(try StructuredDocumentLoader.load(Data("a,b\n1,\"closed\"junk".utf8), type: "csv"))
        let spaced = try StructuredDocumentLoader.load(Data("name,note\n\na,value".utf8), type: "csv")
        XCTAssertEqual(spaced[1].location, "Række 3")
    }
    func testJSONKeepsSiblingFactsTogetherAndGivesUnambiguousPath() throws {
        let rows = try StructuredDocumentLoader.load(Data(#"{"orders":[{"person":"Lars","amount":12.5},{"person":"Eva","amount":20}],"a.b":{"enabled":true}}"#.utf8), type: "json")
        let lars = try XCTUnwrap(rows.first { $0.location == "JSON $.orders[0]" })
        XCTAssertTrue(lars.text.contains("Lars")); XCTAssertTrue(lars.text.contains("12.5")); XCTAssertFalse(lars.text.contains("Eva"))
        XCTAssertTrue(rows.contains { $0.location == #"JSON $["a.b"]"# && $0.text.contains("true") })
    }
    func testInvalidAndOversizeInputsAreRejectedBeforeIndexing() {
        XCTAssertThrowsError(try StructuredDocumentLoader.load(Data("{bad}".utf8), type: "json"))
        XCTAssertThrowsError(try StructuredDocumentLoader.load(Data(repeating: 65, count: 24_001), type: "csv"))
        XCTAssertThrowsError(try StructuredDocumentLoader.load(Data([255,254,0]), type: "csv"))
    }

    func testWordKeepsParagraphsAndNormalXMLCharacters() throws {
        let word = #"<w:document xmlns:w="urn:word"><w:body><w:p><w:r><w:t>Hej &amp; velkommen</w:t></w:r></w:p><w:p><w:r><w:t>Frist: 2030-01-02</w:t></w:r></w:p></w:body></w:document>"#
        let data = try archive(["word/document.xml": word])
        let parts = try OfficeDocumentLoader.load(data, type: "docx")
        XCTAssertEqual(parts.map(\.location), ["Afsnit 1–2"])
        XCTAssertEqual(parts.map(\.text), ["Hej & velkommen\nFrist: 2030-01-02"])
    }

    func testExcelKeepsSheetNameCellReferencesAndCachedFormulaValue() throws {
        let data = try archive([
            "xl/workbook.xml": #"<workbook xmlns:r="urn:rel"><workbookPr date1904="1"/><sheets><sheet name="Budget" r:id="rId3"/></sheets></workbook>"#,
            "xl/_rels/workbook.xml.rels": #"<Relationships><Relationship Id="rId3" Type="urn:relationships/worksheet" Target="worksheets/sheet7.xml"/></Relationships>"#,
            "xl/worksheets/sheet7.xml": #"<worksheet><sheetData><row r="7"><c r="A7" t="s"><v>0</v></c><c r="C7"><f>0+12</f><v>12</v></c><c r="E7" t="inlineStr"><is><t>År</t></is></c><c r="F7" s="1"><v>46023.5</v></c></row></sheetData></worksheet>"#,
            "xl/styles.xml": #"<styleSheet><numFmts><numFmt numFmtId="165" formatCode="yyyy-mm-dd hh:mm"/></numFmts><cellXfs><xf numFmtId="0"/><xf numFmtId="165"/></cellXfs></styleSheet>"#,
            "xl/sharedStrings.xml": "<sst><si><r><t>Hus</t></r><r><t>leje</t></r></si></sst>"
        ])
        let row = try XCTUnwrap(OfficeDocumentLoader.load(data, type: "xlsx").first)
        XCTAssertEqual(row.location, "Ark Budget · række 7")
        XCTAssertEqual(row.text, "A7: Husleje\nC7: 12\nE7: År\nF7: 2030-01-02 12:00")
    }

    func testPowerPointCitesDeckOrderInsteadOfZipNames() throws {
        func slide(_ text: String) -> String {
            #"<p:sld xmlns:p="urn:powerpoint" xmlns:a="urn:drawing"><p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>"# +
                text + "</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld></p:sld>"
        }
        let data = try archive([
            "ppt/presentation.xml": #"<p:presentation xmlns:p="urn:powerpoint" xmlns:r="urn:rel"><p:sldIdLst><p:sldId id="256" r:id="rId2"/><p:sldId id="257" r:id="rId1"/></p:sldIdLst></p:presentation>"#,
            "ppt/_rels/presentation.xml.rels": #"<Relationships><Relationship Id="rId1" Type="urn:relationships/slide" Target="slides/slide1.xml"/><Relationship Id="rId2" Type="urn:relationships/slide" Target="slides/slide2.xml"/></Relationships>"#,
            "ppt/slides/slide1.xml": slide("Andet dias"),
            "ppt/slides/slide2.xml": slide("Første dias")
        ])
        let pages = try OfficeDocumentLoader.load(data, type: "pptx")
        XCTAssertEqual(pages.map(\.location), ["Dias 1", "Dias 2"])
        XCTAssertEqual(pages.map(\.text), ["Første dias", "Andet dias"])
    }

    func testWordReusesCompletedBodyWithoutAnotherCheckpointWrite() throws {
        let data = try archive(["word/document.xml": "<document><body><p><t>Hej fra Word</t></p></body></document>"])
        var saved: Data?
        let original = try OfficeDocumentLoader.load(data, type: "docx",
            progress: .init(saved: nil, persist: { saved = $0 }))
        let checkpoint = try XCTUnwrap(saved)
        let reopened = try OfficeDocumentLoader.load(data, type: "docx",
            progress: .init(saved: checkpoint, persist: { _ in XCTFail("Already parsed") }))
        XCTAssertEqual(reopened, original)
        XCTAssertEqual(reopened.first?.location, "Afsnit 1")
    }

    func testResumedPowerPointKeepsRealSlideOrderAndDoesNotSaveFirstSlideTwice() throws {
        let data = try archive([
            "ppt/presentation.xml": #"<p:presentation xmlns:p="urn:p" xmlns:r="urn:r"><p:sldIdLst><p:sldId r:id="r2"/><p:sldId r:id="r1"/></p:sldIdLst></p:presentation>"#,
            "ppt/_rels/presentation.xml.rels": #"<Relationships><Relationship Id="r1" Type="urn:relationships/slide" Target="slides/a.xml"/><Relationship Id="r2" Type="urn:relationships/slide" Target="slides/b.xml"/></Relationships>"#,
            "ppt/slides/a.xml": "<sld><spTree><p><t>Andet</t></p></spTree></sld>",
            "ppt/slides/b.xml": "<sld><spTree><p><t>Første</t></p></spTree></sld>"
        ])
        try assertResumes(data, type: "pptx", locations: ["Dias 1", "Dias 2"], texts: ["Første", "Andet"])
    }

    func testResumedExcelKeepsSheetNamesAndCellAddresses() throws {
        let data = try archive([
            "xl/workbook.xml": #"<workbook xmlns:r="urn:r"><sheets><sheet name="Budget" r:id="r1"/><sheet name="Salg" r:id="r2"/></sheets></workbook>"#,
            "xl/_rels/workbook.xml.rels": #"<Relationships><Relationship Id="r1" Type="urn:relationships/worksheet" Target="worksheets/first.xml"/><Relationship Id="r2" Type="urn:relationships/worksheet" Target="worksheets/second.xml"/></Relationships>"#,
            "xl/worksheets/first.xml": #"<worksheet><sheetData><row r="7"><c r="A7"><v>12</v></c></row></sheetData></worksheet>"#,
            "xl/worksheets/second.xml": #"<worksheet><sheetData><row r="9"><c r="B9"><v>24</v></c></row></sheetData></worksheet>"#
        ])
        try assertResumes(data, type: "xlsx", locations: ["Ark Budget · række 7", "Ark Salg · række 9"],
                          texts: ["A7: 12", "B9: 24"])
    }

    private func assertResumes(_ data: Data, type: String, locations: [String], texts: [String]) throws {
        var saved: Data?
        let interrupted = OfficeDocumentLoader.Progress(saved: nil) { next in
            if saved != nil { throw CancellationError() }
            saved = next
        }
        XCTAssertThrowsError(try OfficeDocumentLoader.load(data, type: type, progress: interrupted)) {
            XCTAssertTrue($0 is CancellationError)
        }
        let checkpoint = try XCTUnwrap(saved)
        var newWrites = 0
        let resumed = OfficeDocumentLoader.Progress(saved: checkpoint) { _ in newWrites += 1 }
        let result = try OfficeDocumentLoader.load(data, type: type, progress: resumed)
        XCTAssertEqual(newWrites, 1)
        XCTAssertEqual(result.map(\.location), locations)
        XCTAssertEqual(result.map(\.text), texts)
        XCTAssertEqual(result, try OfficeDocumentLoader.load(data, type: type))
    }

    func testOfficeRejectsEntitiesAndPartsOverDecompressionBudget() throws {
        let entity = #"<!DOCTYPE document [<!ENTITY note "Hej">]><document/>"#
        let unsafe = try archive(["word/document.xml": entity])
        XCTAssertThrowsError(try OfficeDocumentLoader.load(unsafe, type: "docx"))
        let oversized = try archive(["word/document.xml": String(repeating: "a", count: 4_000_001)])
        XCTAssertLessThan(oversized.count, 10_000)
        XCTAssertThrowsError(try OfficeDocumentLoader.load(oversized, type: "docx")) {
            XCTAssertEqual($0 as? OfficeDocumentLoader.Failure, .oversized)
        }
    }

    private func archive(_ files: [String: String]) throws -> Data {
        let zip = try Archive(accessMode: .create, pathEncoding: nil)
        for (path, text) in files.sorted(by: { $0.key < $1.key }) {
            let data = Data(text.utf8)
            try zip.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { position, size in
                let offset = Int(position)
                return data.subdata(in: offset..<min(data.count, offset + size))
            }
        }
        return try XCTUnwrap(zip.data)
    }
}
