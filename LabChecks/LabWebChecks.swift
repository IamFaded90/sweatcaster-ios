import Foundation
import PhoneAgentCore

/// Standalone fixture harness. No URLSession or service calls.
@main struct LabWebChecks {
    static func main() throws {
        let search = AgentCall(tool:"web_search", input:"vind Aalborg")
        var state = AgentRecord(owner:UUID(),goal:"Find vind i Aalborg",model:"fixture")
        let requested = try LabWeb.validated(search,record:state)
        precondition(requested == nil)
        for word in ["private", "vind Aalborg 2028", "vind@Aalborg"] {
            do {
                _ = try LabWeb.validated(AgentCall(tool:"web_search",input:word),record:state)
                fatalError("Private/unknown term accepted")
            } catch {}
        }
        let url = "https://example.org/weather"
        let hit = "Title: Vind\nURL: \(url)\nPublished: 2026\nAuthor: Test\nHighlights:\n12 m/s"
        let json = try JSONSerialization.data(withJSONObject:["jsonrpc":"2.0","id":1,
            "result":["content":[["type":"text","text":hit]]]] as [String:Any])
        for frame in [json, Data(("event: message\r\ndata: " + String(decoding:json,as:UTF8.self) + "\r\n\r\n").utf8)] {
            let result = try LabWeb.decode(frame)
            precondition(result == [hit])
        }
        let found = try LabWeb.receipt(search, pages:LabWeb.exaPages([hit,hit],readURL:nil))
        precondition(found.sourceURLs == [url])
        let read = AgentCall(tool:"web_read",input:url)
        precondition((try? LabWeb.validated(read,record:state)) == nil)
        state.receipts = [found]
        let link = try LabWeb.validated(read,record:state)
        precondition(link?.absoluteString == url)
        let page = try LabWeb.receipt(read,pages:LabWeb.exaPages(["# Udsigt\nURL: \(url)\n12 m/s"],readURL:link))
        let fields = try JSONDecoder().decode([String:String].self,from:Data(page.output.utf8))
        precondition(fields["url"] == url && fields["text"]?.contains("12 m/s") == true)
        state.hasSharedFile = true
        precondition((try? LabWeb.validated(read,record:state)) == nil)
        state.hasSharedFile = nil
        state.deletedResults = [found.id]
        precondition((try? LabWeb.validated(read,record:state)) == nil)
        for address in ["https://127.0.0.1", "https://home.local", "https://example.org/private/abc",
                        "http://example.org", "https://user@example.org", "https://example.org/?token=a"] {
            precondition(LabWeb.exaURL(address) == nil)
        }
        print("PASS Exa lab · JSON/SSE, query scope, URL filters, read-back, private and deleted context")
    }
}
