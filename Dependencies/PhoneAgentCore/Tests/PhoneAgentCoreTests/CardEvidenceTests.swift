import Foundation
import XCTest
@testable import PhoneAgentCore

final class CardEvidenceTests: XCTestCase {
    func testObservedCardMustSupportExactNumberGradeAndPrinting() throws {
        let photo = AgentRecord(owner:UUID(),goal:"Hvad er kortet værd?",model:"fixture",
                                context:"Vedhæftet foto: Pikachu English Base 58/102 reverse-holo PSA 10")
        func check(number: String = "58/102", variant: String = "reverse-holo", grade: String = "PSA 10") throws -> CardSaleEvidence.Identity {
            let evidence = CardSaleEvidence.Identity(name:"Pikachu", language:"engelsk", set:"Base", number:number, variant:variant, grade:grade)
            let input = String(decoding: try JSONEncoder().encode(evidence), as: UTF8.self)
            return try CardSaleEvidence.validatedIdentity(input, task:photo)
        }
        XCTAssertNoThrow(try check())
        XCTAssertThrowsError(try check(grade:"PSA 1"))
        XCTAssertThrowsError(try check(number:"58/10"))
        XCTAssertEqual(try check(number:"58").number, "58/102")
        XCTAssertThrowsError(try check(number:"102"))
        XCTAssertThrowsError(try check(variant:"holo"))
        XCTAssertFalse(identity.isSupported(by: "Pikachu English Base 58/102 yellow PSA 1.5"))
        XCTAssertFalse(identity.isSupported(by: "Pikachu English Base 58/102 yellow PSA 1 or PSA 10"))
        XCTAssertFalse(identity.isSupported(by: "Pikachu English Base Set 2 58/102 yellow PSA 1"))
        XCTAssertFalse(CardSaleEvidence.Identity(name:"Pikachu", language:"English", set:"Base", number:"58/102", variant:"unknown", grade:"PSA 1").complete)
        var corrected = photo
        corrected.clarifications = ["Graden er PSA 9."]
        let changed = CardSaleEvidence.Identity(name:"Pikachu", language:"English", set:"Base", number:"58/102", variant:"reverse-holo", grade:"PSA 9")
        XCTAssertEqual(try CardSaleEvidence.validatedIdentity(String(decoding:try JSONEncoder().encode(changed), as:UTF8.self), task:corrected), changed)
    }

    func testFeesAmbiguousPricesAndUnrelatedSaleCannotSetValue() throws {
        let item = sale("https://example.test/a")
        func hasSale(_ quote: String, _ amount: Double) throws -> Bool {
            let candidate = CardSaleEvidence.Sale(url:item.url,date:item.date,amount:amount,currency:"DKK",quote:quote,shipping:nil,fees:nil)
            return try report([candidate]).contains("Kildeuddrag:")
        }
        let quoted = item.quote + "Shipping: DKK 30. Fees: 7 DKK."
        XCTAssertTrue(try hasSale(quoted, 100))
        XCTAssertFalse(try hasSale(quoted, 30))
        XCTAssertFalse(try hasSale(quoted, 7))
        XCTAssertFalse(try hasSale(item.quote + "+ 30 DKK postage", 30))
        XCTAssertFalse(try hasSale(item.quote + " Another sale: DKK 300.", 300))
        XCTAssertFalse(try hasSale(item.quote + " Another sale: DKK 300.", 100))
    }
    func testAReidentifiedOrDeletedCardCannotReuseThePreviousIdentity() throws {
        var task = AgentRecord(owner:UUID(),goal:"Vurder kortet",model:"fixture")
        func receipt(for card: CardSaleEvidence.Identity) throws -> AgentReceipt {
            let input = String(decoding: try JSONEncoder().encode(card), as:UTF8.self)
            return .init(call:.init(tool:"card_identity",input:input),output:input,verified:true)
        }
        let request = CardSaleEvidence.Request(identity:identity,sales:[],budgetDKK:nil,rates:nil)
        let payload = String(decoding:try JSONEncoder().encode(request), as:UTF8.self)
        let observed = try receipt(for:identity)
        task.receipts.append(observed)
        XCTAssertNoThrow(try CardSaleEvidence.validatedRequest(payload, task:task))
        task.deletedResults.insert(observed.id)
        XCTAssertThrowsError(try CardSaleEvidence.validatedRequest(payload, task:task))
        task.deletedResults = []
        task.receipts.append(try receipt(for:.init(name:identity.name,language:identity.language,set:identity.set,number:identity.number,variant:identity.variant,grade:"PSA 10")))
        XCTAssertThrowsError(try CardSaleEvidence.validatedRequest(payload, task:task))
    }

    func testCompactRequestUsesOnlyPreviouslyReadAndStillAvailableSales() throws {
        var task = AgentRecord(owner:UUID(),goal:"Vurder kortet",model:"fixture")
        let card = String(decoding: try JSONEncoder().encode(identity), as: UTF8.self)
        task.receipts.append(.init(call:.init(tool:"card_identity",input:card),output:card,verified:true))
        func page(tool: String, id: Int, line: String) throws -> AgentReceipt {
            let data = try JSONEncoder().encode(["url":"https://example.test/\(id)", "text":line])
            return .init(call:.init(tool:tool,input:""),output:String(decoding:data,as:UTF8.self),verified:true)
        }
        for price in [120,140,160] {
            task.receipts.append(try page(tool:"web_read",id:price,line:sale("",amount:Double(price),extra:"Shipping: 15 DKK. Fees: unknown.").quote))
        }
        task.receipts.append(try page(tool:"web_search",id:500,line:sale("",amount:500).quote))
        task.receipts.append(try page(tool:"web_read",id:800,line:sale("",amount:800,grade:"PSA 10").quote))
        XCTAssertTrue(CardSaleEvidence.canEstimateFromReadPages(task, now:now))
        var request = try CardSaleEvidence.validatedRequest("{}",task:task)
        var output = try CardSaleEvidence.report(request,task:task,now:now)
        XCTAssertTrue(output.contains("højst 126 DKK"))
        XCTAssertEqual(output.components(separatedBy:"Fragt: 15.0; gebyrer: ukendt").count - 1,3)
        XCTAssertFalse(output.contains("https://example.test/500"))
        XCTAssertFalse(output.contains("https://example.test/800"))
        task.deletedResults.insert(task.receipts[1].id)
        XCTAssertFalse(CardSaleEvidence.canEstimateFromReadPages(task, now:now))
        request = try CardSaleEvidence.validatedRequest("{}",task:task)
        output = try CardSaleEvidence.report(request,task:task,now:now)
        XCTAssertTrue(output.contains("For få offentligt dokumenterede"))
    }

    @MainActor func testPhotoLookupRequiresExactIdentityBeforeSharingAnyTerms() async throws {
        var task = AgentRecord(owner:UUID(),goal:"Hvad er kortet værd? Vis dokumenterede salg.",model:"fixture",
                               context:"Vedhæftet foto: Pikachu English Base 58/102 yellow PSA 1\nPrivat note: Birgits adresse")
        let query = "psa grade price Birgits adresse"
        XCTAssertNil(CardSaleEvidence.publicSearchTerms(query, task:task))
        let input = String(decoding:try JSONEncoder().encode(identity),as:UTF8.self)
        let payload = try await CardSaleEvidence.captureIdentity(task) { _, _ in input }
        task.receipts.append(.init(call:.init(tool:"card_identity",input:payload),output:payload,verified:true))
        XCTAssertEqual(CardSaleEvidence.publicSearchTerms(query, task:task), identity.terms + " sold")
        do {
            _ = try await CardSaleEvidence.captureIdentity(task) { _, _ in input.replacingOccurrences(of:"PSA 1", with:"") }
            XCTFail("An ambiguous observation must request the missing detail.")
        } catch { XCTAssertEqual(error.localizedDescription, "Hvilken grade står på etiketten, eller er kortet ugradueret?") }
        task.deletedResults.insert(task.receipts[0].id)
        XCTAssertNil(CardSaleEvidence.publicSearchTerms(query, task:task))
    }

    @MainActor func testReportCanBeDeliveredWhenItCoversTheRequest() async throws {
        let task = AgentRecord(owner:UUID(),goal:"Giv mig et forsigtigt maksbud i DKK. Byd ikke.",model:"fixture")
        let remaining = try await CardSaleEvidence.remainingRequirement(task:task, report:"Verificeret maksbud for kortet 126 DKK.") { prompt, rules in
            XCTAssertEqual(rules, CardSaleEvidence.coverageRules)
            XCTAssertTrue(prompt.contains(task.goal)); XCTAssertTrue(prompt.contains("126 DKK"))
            return #"{"pass":true,"issue":""}"#
        }
        XCTAssertNil(remaining)
    }

    func testUnreadSalePagesComeOnlyFromTheCardsSearchAndAreNeverRepeatedOnReopen() throws {
        var task = AgentRecord(owner:UUID(),goal:"Vurder kortet",model:"fixture")
        let label = String(decoding:try JSONEncoder().encode(identity),as:UTF8.self)
        task.receipts.append(.init(call:.init(tool:"card_identity",input:label),output:label,verified:true))
        let search = AgentCall(tool:"web_search",input:identity.terms + " sold")
        task.calls.append(search)
        var sources = AgentReceipt(call:search,output:"søgeresultater",verified:true)
        sources.sourceURLs = ["https://example.test/first","https://example.test/second","https://example.test/third"]
        task.receipts.append(sources)
        task.calls.append(.init(tool:"web_read",input:"https://example.test/first"))
        task.attemptedCardSources = ["https://example.test/second"]
        let reopened = try JSONDecoder().decode(AgentRecord.self,from:JSONEncoder().encode(task))
        XCTAssertEqual(CardSaleEvidence.nextUnreadSalePage(reopened,input:"{}",now:now),"https://example.test/third")
        task.attemptedCardSources = (0..<5).map(String.init)
        XCTAssertNil(CardSaleEvidence.nextUnreadSalePage(task,input:"{}",now:now))
        task.attemptedCardSources = []
        let other = AgentCall(tool:"web_search",input:"brugt cykel")
        task.calls.append(other)
        var otherSources = AgentReceipt(call:other,output:"other",verified:true)
        otherSources.sourceURLs = ["https://example.test/cycle"]
        task.receipts.append(otherSources)
        XCTAssertNil(CardSaleEvidence.nextUnreadSalePage(task,input:"{}",now:now))
    }

    @MainActor func testAnAdditionalRequestedDeliverableStaysOpenAfterValuation() async throws {
        let task = AgentRecord(owner:UUID(),goal:"Vurder kortet og skriv en kort besked til sælgeren. Send den ikke.",model:"fixture")
        let remaining = try await CardSaleEvidence.remainingRequirement(task:task, report:"Kortvurdering 126 DKK.") { _, _ in
            #"{"pass":false,"issue":"Skriv den ønskede besked til sælgeren."}"#
        }
        XCTAssertEqual(remaining, "Skriv den ønskede besked til sælgeren.")
    }
    func testUnsoldAndSoldOutListingsAreNotSales() throws {
        let item = sale("https://example.test/unsold")
        for marker in ["Unsold", "Not sold", "Sold out", "Ikke solgt", "Udsolgt", "Nicht verkauft"] {
            let source = CardSaleEvidence.Sale(url:item.url,date:item.date,amount:100,currency:"DKK",quote:item.quote.replacingOccurrences(of:"Sold",with:marker),shipping:nil,fees:nil)
            XCTAssertFalse(try report([source]).contains("Kildeuddrag:"),marker)
        }
    }
    func testVisibleSaleDateSupportsWrittenMonthsButNotAnotherDate() throws {
        let item = sale("https://example.test/date")
        for dateText in ["Nov 1, 2026", "November 1, 2026", "1 november 2026", "01.11.2026"] {
            let quote = item.quote.replacingOccurrences(of:item.date,with:dateText)
            let source = CardSaleEvidence.Sale(url:item.url,date:item.date,amount:100,currency:"DKK",quote:quote,shipping:nil,fees:nil)
            XCTAssertTrue(try report([source]).contains("Kildeuddrag:"), dateText)
        }
        let wrong = CardSaleEvidence.Sale(url:item.url,date:item.date,amount:100,currency:"DKK",quote:item.quote.replacingOccurrences(of:item.date,with:"Nov 2, 2026"),shipping:nil,fees:nil)
        XCTAssertFalse(try report([wrong]).contains("Kildeuddrag:"))
    }
    func testConversionRequiresDatedEvidenceOfDirectionAndOneUnit() throws {
        let sales = (0..<3).map { index in
            CardSaleEvidence.Sale(url:"https://example.test/usd/\(index)",date:"2026-11-01",amount:100,currency:"USD",quote:"Sold Nov 1, 2026 Pikachu English Base 58/102 yellow PSA 1 USD 100",shipping:nil,fees:nil)
        }
        func check(_ quote: String, date: String = "2026-12-01") throws -> String {
            let rate = CardSaleEvidence.Rate(currency:"USD",sourceURL:"https://example.test/rate",date:date,quote:quote,toDKK:7)
            var pages = Dictionary(uniqueKeysWithValues: sales.map { ($0.url,$0.quote) }); pages[rate.sourceURL]=quote
            return try CardSaleEvidence.report(.init(identity:identity,sales:sales,budgetDKK:nil,rates:[rate]),pages:pages,now:now)
        }
        XCTAssertTrue(try check("2026-12-01: 1 USD = 7 DKK").contains("højst 630 DKK"))
        XCTAssertTrue(try check("Dec 1, 2026 USD/DKK: 7").contains("højst 630 DKK"))
        for quote in ["2026-12-01: 1 DKK = 7 USD", "2026-12-01: 100 USD = 7 DKK", "2026-12-01: USD DKK 7", "2026-12-01: 1 USD = 70 DKK"] {
            XCTAssertTrue(try check(quote).contains("For få offentligt dokumenterede"),quote)
        }
        XCTAssertTrue(try check("2026-11-01: 1 USD = 7 DKK",date:"2026-11-01").contains("For få offentligt dokumenterede"))
    }
    func testLargeEvidenceReportKeepsBidAndLabelsMissingDisplayedDetails() throws {
        let sales=(0..<10).map { index in
            sale("https://example.test/"+String(repeating:"x",count:1000)+String(index),extra:String(repeating:" extra",count:160))
        }
        let output=try report(sales)
        XCTAssertLessThan(output.count,12_000)
        XCTAssertTrue(String(output.prefix(2000)).contains("højst 90 DKK"))
        XCTAssertTrue(output.contains("Flere kildedetaljer"))
    }
    let now = Date(timeIntervalSince1970: 1796428800)
    let identity = CardSaleEvidence.Identity(name: "Pikachu", language: "English", set: "Base", number: "58/102", variant: "yellow", grade: "PSA 1")
    func sale(_ url: String, amount: Double = 100, grade: String = "PSA 1", extra: String = "", shipping: Double? = nil, fees: Double? = nil) -> CardSaleEvidence.Sale {
        .init(url: url, date: "2026-11-01", amount: amount, currency: "DKK", quote: "Sold 2026-11-01 Pikachu English Base 58/102 yellow \(grade) \(Int(amount)) DKK \(extra)", shipping: shipping, fees: fees)
    }
    func report(_ sales: [CardSaleEvidence.Sale]) throws -> String {
        try CardSaleEvidence.report(.init(identity: identity, sales: sales, budgetDKK: nil, rates: nil), pages: Dictionary(sales.map { ($0.url, $0.quote) }, uniquingKeysWith: { first,_ in first }), now: now)
    }
    func testCanonicalSaleIDsCannotInflateConfidence() throws {
        let aliases = ["https://www.ebay.com/itm/card/123456789012", "https://www.ebay.de/itm/123456789012?campaign=1", "https://www.ebay.com/itm/123456789012#details"]
        let output = try report(aliases.map { sale($0) })
        XCTAssertEqual(output.components(separatedBy: "Kildeuddrag:").count - 1, 1)
        XCTAssertTrue(output.contains("For få offentligt dokumenterede"))
    }
    func testWrongGradeAndUnprovenFeesAreExcluded() throws {
        let output = try report([sale("https://example.test/a", grade: "PSA 10"), sale("https://example.test/b", extra: "Shipping: 30 DKK. Fees: unknown", shipping: 100, fees: 30)])
        XCTAssertEqual(output.components(separatedBy: "Kildeuddrag:").count - 1, 1)
        XCTAssertTrue(output.contains("Fragt: ukendt; gebyrer: ukendt"))
        let valid = try report([sale("https://example.test/c", extra: "Shipping: 30 DKK. Fees: 5 DKK", shipping: 30, fees: 5)])
        XCTAssertTrue(valid.contains("Fragt: 30.0; gebyrer: 5.0"))
    }
    func testEvenSalesMedianAndHiddenAcceptedOfferOnPage() throws {
        let sales = [100, 200, 300, 400].map { sale("https://example.test/\($0)", amount: Double($0)) }
        XCTAssertTrue(try report(sales).contains("højst 225 DKK"))
        let item = sales[0]
        let result = try CardSaleEvidence.report(.init(identity: identity, sales: [item], budgetDKK: nil, rates: nil), pages: [item.url: item.quote + " Best offer accepted; exact amount hidden"], now: now)
        XCTAssertFalse(result.contains("Kildeuddrag:"))
    }
}
