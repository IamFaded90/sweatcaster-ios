import Foundation
import XCTest
@testable import SweatCaster

final class AgentInternetTests: XCTestCase {
    func testThreadEvidenceIsBoundToOneThreadAndLabelsPartialCoverage() throws {
        let reply: [String: Any] = ["id": "m2", "threadId": "t1", "sender": "Bo", "messageText": "Fragt er ikke aftalt."]
        let first: [String: Any] = ["id": "m1", "threadId": "t1", "sender": "Eva", "messageText": "Se bilaget."]
        let result = try AgentInternetPayload.thread(["id": "t1", "messages": [first, reply, reply]], expectedID: "t1")
        XCTAssertTrue(result.complete)
        XCTAssertTrue(result.text.contains("Se bilaget.")); XCTAssertTrue(result.text.contains("Fragt er ikke aftalt."))
        XCTAssertEqual(result.text.components(separatedBy: "Mail m2").count, 2)
        XCTAssertThrowsError(try AgentInternetPayload.thread(["messages": [first, ["id": "other", "threadId": "t2"]]], expectedID: "t1"))
        XCTAssertThrowsError(try AgentInternetPayload.thread(["id": "t2", "messages": [first]], expectedID: "t1"))
        let partial = try AgentInternetPayload.thread(["messages": [first], "nextPageToken": "more"], expectedID: "t1")
        XCTAssertFalse(partial.complete); XCTAssertTrue(partial.text.contains("delvist læst"))
        XCTAssertFalse(try AgentInternetPayload.thread(["messages": [["id": "m2", "threadId": "t1", "snippet": "Et uddrag"]]], expectedID: "t1").complete)
    }
    func testEmptyInboxIsDistinctFromInvalidResponse() throws {
        XCTAssertTrue(try AgentInternetPayload.mails(["messages": [[String: Any]]()]).isEmpty)
        XCTAssertThrowsError(try AgentInternetPayload.mails(["error": "not authorized"]))
        XCTAssertThrowsError(try AgentInternetPayload.mails(["messages": [["id": "../invalid"]]]))
        let mails = try AgentInternetPayload.mails(["messages": [
            ["messageId": "abc123", "subject": "Fredag", "sender": "Test", "threadId": "def456"],
            ["messageId": "abc123", "subject": "Dublet"], ["id": "abc124", "subject": "Lørdag"]
        ]])
        XCTAssertEqual(mails.map(\.id), ["abc123", "abc124"])
        XCTAssertEqual(mails.first?.threadID, "def456")
    }

    func testCleanupUsesFixedSearchAndLinksToTheVerifiedAccount() throws {
        XCTAssertEqual(AgentPhoneGmailCleanup.Age.ninetyDays.query,
                       "in:inbox is:read category:promotions older_than:90d -is:starred -is:important")
        for age in AgentPhoneGmailCleanup.Age.allCases {
            XCTAssertTrue(age.query.contains("older_than:\(age.rawValue)d"))
        }
        let url = try XCTUnwrap(AgentPhoneGmailCleanup.gmailURL(conversationID: "abc123", account: "test+mail@example.com"))
        let parts = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(parts.scheme, "https")
        XCTAssertEqual(parts.host, "mail.google.com")
        XCTAssertEqual(parts.queryItems, [.init(name: "authuser", value: "test+mail@example.com")])
        XCTAssertTrue(url.absoluteString.contains("test%2Bmail"))
        XCTAssertEqual(parts.fragment, "all/abc123")
        XCTAssertNil(AgentPhoneGmailCleanup.gmailURL(conversationID: "../wrong", account: "test+mail@example.com"))
        XCTAssertNil(AgentPhoneGmailCleanup.gmailURL(conversationID: "abc123", account: "wrong"))
    }

    @MainActor func testPhoneArchiveChangesOnlySelectedEligibleMessagesAndVerifiesAfterwards() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let journal = AgentPhoneGmailCleanup.Journal(root: root)
        let scope = AgentPhoneGmailCleanup.Scope(accountID: "account-a", address: "owner@example.test")
        let targets = ["approved", "important", "already"].map { AgentPhoneGmailCleanup.Target(id: $0, threadID: "thread") }
        var labels = ["approved": ["INBOX", "CATEGORY_PROMOTIONS"], "important": ["INBOX", "CATEGORY_PROMOTIONS", "IMPORTANT"],
                      "already": ["CATEGORY_PROMOTIONS"], "not-selected": ["INBOX", "CATEGORY_PROMOTIONS"]]
        var reads: [String] = [], writes: [String] = []
        let outcomes = try await AgentPhoneGmailCleanup.archive(targets, scope: scope, journal: journal, read: { id in
            reads.append(id)
            return ["id": id, "threadId": "thread", "labelIds": labels[id] ?? []]
        }, removeInbox: { id in
            writes.append(id)
            labels[id]?.removeAll { $0 == "INBOX" }
        })
        XCTAssertEqual(outcomes, ["approved": .archived, "important": .protected, "already": .alreadyArchived])
        XCTAssertEqual(reads, ["approved", "approved", "important", "already"])
        XCTAssertEqual(writes, ["approved"])
        XCTAssertEqual(try journal.load(scope), [])
    }

    @MainActor func testPhoneArchiveNeverResendsAnUncertainWriteWithoutFreshReview() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let scope = AgentPhoneGmailCleanup.Scope(accountID: "account-a", address: "owner@example.test")
        let other = AgentPhoneGmailCleanup.Scope(accountID: "account-b", address: "other@example.test")
        let targets = ["first", "second"].map { AgentPhoneGmailCleanup.Target(id: $0, threadID: "thread") }
        let read: @MainActor (String) async throws -> [String: Any] = { id in
            ["id": id, "threadId": "thread", "labelIds": ["INBOX", "CATEGORY_PROMOTIONS"]]
        }
        var writes: [String] = []
        let first = try await AgentPhoneGmailCleanup.archive(targets, scope: scope, journal: .init(root: root), read: read) { id in
            writes.append(id)
            throw URLError(.timedOut)
        }
        XCTAssertEqual(first, ["first": .uncertain, "second": .notProcessed])
        let recovered = AgentPhoneGmailCleanup.Journal(root: root)
        XCTAssertEqual(try recovered.load(scope), ["first"])
        XCTAssertEqual(try recovered.load(other), [])
        let checked = try await AgentPhoneGmailCleanup.archive([targets[0]], scope: scope, journal: recovered, read: read) { id in
            writes.append(id)
        }
        XCTAssertEqual(writes, ["first"])
        XCTAssertEqual(checked, ["first": .inInbox])
        XCTAssertEqual(try recovered.load(scope), [])
    }

    func testArchiveVerificationRequiresTheExactMessageThreadAndLabels() {
        let target = AgentPhoneGmailCleanup.Target(id: "abc123", threadID: "thread")
        let valid: [String: Any] = ["id": "abc123", "threadId": "thread", "labelIds": ["CATEGORY_PROMOTIONS"]]
        XCTAssertEqual(AgentPhoneGmailCleanup.messageState(valid, target: target)?.outsideInbox, true)
        XCTAssertNil(AgentPhoneGmailCleanup.messageState(["id": "abc123", "threadId": "thread"], target: target))
        var wrong = valid
        wrong["threadId"] = "other"
        XCTAssertNil(AgentPhoneGmailCleanup.messageState(wrong, target: target))
        wrong = valid
        wrong["labelIds"] = ["TRASH"]
        XCTAssertEqual(AgentPhoneGmailCleanup.messageState(wrong, target: target)?.outsideInbox, false)
    }

    func testMailBodyUsesRequestedMessageAndPrefersPlainTextOverHTML() throws {
        let plain = "Mødet er fredag klokken 14."
        let encoded = Data(plain.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let mail: [String: Any] = ["messageId": "abc123", "threadId": "def456", "payload": [
            "mimeType": "multipart/alternative", "parts": [
                ["mimeType": "text/html", "body": ["data": Data("<p>HTML</p>".utf8).base64EncodedString()]],
                ["mimeType": "text/plain", "body": ["data": encoded]]
            ]
        ]]
        XCTAssertEqual(try AgentInternetPayload.message(mail, expectedID: "abc123").text, plain)
        XCTAssertThrowsError(try AgentInternetPayload.message(mail, expectedID: "another"))
        XCTAssertThrowsError(try AgentInternetPayload.message(["messageText": plain], expectedID: "abc123"))
    }

    func testHTMLMailNeverExecutesOrIncludesTrackingCodeAndExcerptIsLabelled() throws {
        let html = "<style>hidden CSS</style><script>tracking()</script><p>Hej &amp; tak</p><img src='https://example.com/pixel'>"
        let mail: [String: Any] = ["id": "abc123", "payload": ["mimeType": "text/html",
            "body": ["data": Data(html.utf8).base64EncodedString()]]]
        XCTAssertEqual(try AgentInternetPayload.message(mail, expectedID: "abc123").text, "Hej & tak")
        let excerpt = try AgentInternetPayload.message(["id": "abc123", "snippet": "Hej"], expectedID: "abc123")
        XCTAssertTrue(excerpt.text.hasPrefix("Kort uddrag"))
        let large = try AgentInternetPayload.message(["id": "abc123", "messageText": String(repeating: "x", count: 13_000)], expectedID: "abc123")
        XCTAssertTrue(large.text.hasSuffix("Resten kan læses i Gmail."))
    }

    func testSourcesAreDeduplicatedAndSnippetsAreNotClaimedAsFullPages() throws {
        let rows: [[String: Any]] = [
            ["url": "https://example.com/news", "title": "Nyhed", "content": "Et kildeuddrag"],
            ["url": "https://example.com/news", "content": "Gentaget"],
            ["url": "javascript:alert(1)", "content": "Ikke en kilde"],
            ["url": "https://secret@example.com", "content": "Ikke en kilde"],
            ["url": "https://example.com/empty", "content": ""]
        ]
        let pages = try AgentInternetPayload.pages(["response_data": ["results": rows]], extracted: false)
        XCTAssertEqual(pages.count, 1)
        XCTAssertEqual(pages[0].text, "Et kildeuddrag")
        XCTAssertFalse(pages[0].readPage)
        XCTAssertThrowsError(try AgentInternetPayload.pages(["results": rows], extracted: true))
        XCTAssertThrowsError(try AgentInternetPayload.pages(["error": "quota"], extracted: false))
    }

    func testExaSearchAndFetchKeepSourceIdentityAndEvidenceType() throws {
        let first = """
        Title: Lokalt vejr
        URL: https://example.com/weather
        Published: N/A
        Author: N/A
        Highlights:
        # Aalborg

        12. dec · kl. 12 · 2 °C
        """
        let duplicate = first.replacingOccurrences(of: "2 °C", with: "99 °C")
        let privateLink = first.replacingOccurrences(of: "weather", with: "weather?access_token=secret")
        let search = try AgentInternetPayload.exaPages([first, duplicate, privateLink], readURL: nil)
        XCTAssertEqual(search.count, 1)
        XCTAssertEqual(search[0].text, "# Aalborg · 12. dec · kl. 12 · 2 °C")
        XCTAssertFalse(search[0].readPage)

        let read = "# Lokalt vejr\nURL: https://example.com/weather\n\nVejrudsigten.\n\nTo timer."
        XCTAssertThrowsError(try AgentInternetPayload.exaPages([first], readURL: search[0].url))
        XCTAssertThrowsError(try AgentInternetPayload.exaPages([read.replacingOccurrences(of: "/weather", with: "/other")], readURL: search[0].url))
        XCTAssertNil(AgentInternetPayload.exaURL("https://127.0.0.1/weather"))
        let pages = try AgentInternetPayload.exaPages([read], readURL: search[0].url)
        XCTAssertEqual(pages[0].text, "Vejrudsigten.\n\nTo timer.")
        XCTAssertTrue(pages[0].readPage)
    }

    func testInstantSearchCannotSilentlySpendBalance() {
        XCTAssertFalse(AgentInternetPayload.searchNeedsConsent(["has_active_connection": true], slug: "TAVILY_SEARCH"))
        XCTAssertTrue(AgentInternetPayload.searchNeedsConsent(["instant_account": [:]], slug: "TAVILY_SEARCH"))
        XCTAssertTrue(AgentInternetPayload.searchNeedsConsent(["instant_account": ["prices": [
            "TAVILY_SEARCH": ["discount": "50"]]]], slug: "TAVILY_SEARCH"))
        XCTAssertFalse(AgentInternetPayload.searchNeedsConsent(["instant_account": ["prices": [
            "TAVILY_SEARCH": ["discount": "100"]]]], slug: "TAVILY_SEARCH"))
    }

    @MainActor func testReadUsesPCWhenAvailableAndPhoneOnceWhenPCIsOffline() async throws {
        var calls = 0
        let pc = try await AgentInternetRead.run(phoneAvailable: true, computer: { "PC" }, mayFallback: { _ in true }) {
            calls += 1; return "iPhone"
        }
        XCTAssertEqual(pc, "PC")
        XCTAssertEqual(calls, 0)
        let phone: String = try await AgentInternetRead.run(phoneAvailable: true,
            computer: { throw URLError(.cannotConnectToHost) }, mayFallback: { _ in true }) {
                calls += 1; return "iPhone"
            }
        XCTAssertEqual(phone, "iPhone")
        XCTAssertEqual(calls, 1)
        let direct = try await AgentInternetRead.run(phoneAvailable: true, computer: nil, mayFallback: { _ in false }) { "direct" }
        XCTAssertEqual(direct, "direct")
    }

    @MainActor func testCancellationAndRejectedAccessNeverTriggerAnotherRequest() async {
        for error in [URLError(.cancelled), URLError(.userAuthenticationRequired)] {
            var calls = 0
            do {
                let _: String = try await AgentInternetRead.run(phoneAvailable: true,
                    computer: { throw error }, mayFallback: { _ in error.code == .cancelled }) {
                        calls += 1; return "unexpected"
                    }
                XCTFail("A cancelled or rejected lookup must fail")
            } catch { }
            XCTAssertEqual(calls, 0)
        }
        var calls = 0
        do {
            let _: String = try await AgentInternetRead.run(phoneAvailable: false,
                computer: { throw URLError(.cannotConnectToHost) }, mayFallback: { _ in true }) {
                    calls += 1; return "unexpected"
                }
        } catch { }
        XCTAssertEqual(calls, 0)
    }
}
