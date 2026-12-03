import Foundation
import XCTest
@testable import SweatCaster

final class DirectCloudTests: XCTestCase {
    final class MemoryStore: DirectCloudCredentialStore {
        var items: [DirectCloudProvider: DirectCloudCredential] = [:]
        func load(_ provider: DirectCloudProvider) -> DirectCloudCredential? { items[provider] }
        func save(_ credential: DirectCloudCredential, for provider: DirectCloudProvider) throws { items[provider] = credential }
        func remove(_ provider: DirectCloudProvider) throws { items[provider] = nil }
    }

    private func key(_ provider: DirectCloudProvider, end: String = "test") -> String {
        (provider == .openAI ? "sk-" : "sk-ant-") + String(repeating: "x", count: 32) + end
    }

    private func result(_ request: URLRequest, _ json: [String: Any], status: Int = 200) throws -> (Data, HTTPURLResponse) {
        let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status,
                                                     httpVersion: "HTTP/1.1", headerFields: nil))
        return (try JSONSerialization.data(withJSONObject: json), response)
    }

    @MainActor func testKeysAndHistoryStayWithSelectedTransportAndCatalogSurvivesReopening() async throws {
        let store = MemoryStore()
        let openKey = key(.openAI, end: "1234"), claudeKey = key(.anthropic, end: "5678")
        let turns = [["role": "system", "content": "Svar på dansk."], ["role": "user", "content": "Min idé er grøn."],
                     ["role": "assistant", "content": "Fint."], ["role": "user", "content": "Hvilken farve?"]]
        var requests: [URLRequest] = []
        let send: (URLRequest) async throws -> (Data, HTTPURLResponse) = { request in
            requests.append(request)
            let url = try XCTUnwrap(request.url)
            if url.host == "api.openai.com" {
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer " + openKey)
                XCTAssertNil(request.value(forHTTPHeaderField: "x-api-key"))
                if url.path == "/v1/models" {
                    XCTAssertNil(request.httpBody)
                    return try self.result(request, ["data": [["id": "gpt-6.2-sol"], ["id": "whisper-1"],
                                                                ["id": "gpt-6.2-sol-2026-10-01"], ["id": "gpt-image-2"]]])
                }
                XCTAssertEqual(url.path, "/v1/responses")
                let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                XCTAssertEqual(body["input"] as? [[String: String]], Array(turns.dropFirst()))
                XCTAssertEqual(body["instructions"] as? String, turns[0]["content"])
                XCTAssertEqual(body["store"] as? Bool, false)
                return try self.result(request, ["status": "completed", "model": "gpt-6.2-sol", "output": [
                    ["type": "reasoning", "summary": [["text": "internt"]]],
                    ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": "Grøn."]]]]])
            }
            XCTAssertEqual(url.host, "api.anthropic.com")
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), claudeKey)
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
            if url.path == "/v1/models" { return try self.result(request, ["data": [["id": "claude-sonnet-5-5"]]]) }
            XCTAssertEqual(url.path, "/v1/messages")
            let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["messages"] as? [[String: String]], Array(turns.dropFirst()))
            XCTAssertEqual(body["system"] as? String, turns[0]["content"])
            return try self.result(request, ["model": "claude-sonnet-5-5", "content": [
                ["type": "thinking", "thinking": "internt"], ["type": "text", "text": "Grøn."]]])
        }
        let accounts = DirectCloudAccounts(store: store, send: send)
        try await accounts.install(.openAI, key: openKey)
        try await accounts.install(.anthropic, key: claudeKey)
        XCTAssertEqual(requests.map(\.httpMethod), ["GET", "GET"])
        let reopened = DirectCloudAccounts(store: store, send: send)
        XCTAssertEqual(reopened.keySuffix(for: .openAI), "1234")
        XCTAssertEqual(reopened.keySuffix(for: .anthropic), "5678")
        XCTAssertEqual(reopened.models(for: .openAI), ["gpt-6.2-sol"])
        for provider in DirectCloudProvider.allCases {
            let model = try XCTUnwrap(reopened.models(for: provider).first)
            let reply = try await reopened.reply(provider: provider, model: model, messages: turns)
            XCTAssertEqual(reply.text, "Grøn.")
            XCTAssertEqual(reply.modelID, model)
        }
        try reopened.remove(.openAI)
        XCTAssertTrue(reopened.models(for: .openAI).isEmpty)
        XCTAssertNil(reopened.keySuffix(for: .openAI))
        XCTAssertEqual(reopened.models(for: .anthropic), ["claude-sonnet-5-5"])
        do {
            _ = try await reopened.reply(provider: .openAI, model: "gpt-6.2-sol", messages: turns)
            XCTFail("Removed credentials must never be used")
        } catch { XCTAssertEqual(requests.count, 4) }
    }

    @MainActor func testReplacementAndOfflineFailurePreserveVerifiedCredentialsWithoutCrossProviderRequests() async throws {
        let oldKey = key(.openAI, end: "0000")
        let store = MemoryStore()
        try store.save(DirectCloudCredential(key: oldKey, models: ["gpt-6.2-sol"]), for: .openAI)
        var requests = 0
        let accounts = DirectCloudAccounts(store: store) { request in
            requests += 1
            if requests == 1 { return try self.result(request, ["error": "secret message"], status: 401) }
            throw URLError(.notConnectedToInternet)
        }
        do { try await accounts.install(.openAI, key: key(.anthropic)); XCTFail("Accepted Anthropic credential at OpenAI") }
        catch { XCTAssertEqual(requests, 0) }
        do { try await accounts.install(.openAI, key: key(.openAI, end: "bad1")); XCTFail("Accepted rejected key") }
        catch { XCTAssertFalse(error.localizedDescription.contains("secret message")) }
        do { try await accounts.refresh(.openAI); XCTFail("Offline refresh succeeded") }
        catch { XCTAssertEqual(error.localizedDescription, "Forbind iPhone til internettet for at bruge OpenAI.") }
        XCTAssertEqual(store.load(.openAI)?.key, oldKey)
        XCTAssertEqual(accounts.models(for: .openAI), ["gpt-6.2-sol"])
        XCTAssertTrue(accounts.models(for: .anthropic).isEmpty)
        XCTAssertEqual(requests, 2)
    }

    @MainActor func testRemoveDuringRefreshDoesNotResurrectKey() async throws {
        let store = MemoryStore()
        try store.save(DirectCloudCredential(key: key(.openAI), models: ["gpt-6.2-sol"]), for: .openAI)
        var pending: CheckedContinuation<Void, Never>?
        let accounts = DirectCloudAccounts(store: store) { request in
            await withCheckedContinuation { pending = $0 }
            return try self.result(request, ["data": [["id": "gpt-6.2-sol"]]])
        }
        let refresh = Task { try await accounts.refresh(.openAI) }
        while pending == nil { await Task.yield() }
        try accounts.remove(.openAI)
        pending?.resume()
        do { try await refresh.value; XCTFail("A superseded refresh must not save its key") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertNil(store.load(.openAI))
    }
}
