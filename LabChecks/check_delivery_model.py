"""Run the delivery model offline with minimal receipt stubs and the actual web URL policy."""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1] / "EngineLab"
model = (root / "LabDeliveryView.swift").read_text(encoding="utf-8-sig").split("#if canImport(UIKit)")[0]
web = (root / "LabWeb.swift").read_text(encoding="utf-8-sig")
policy = web[web.index("    static func url("):web.index("    enum WebFailure")]
stub = """
struct AgentReceipt {
    let id = UUID()
    let tool: String
    let output: String
    var verified: Bool
    var sourceURLs: [String]?
}
enum LabWeb {
""" + policy + "}\n"
test = r'''
let url = "https://example.org/a"
let search = AgentReceipt(tool:"web_search", output:"Title\n\(url)\nExample", verified:true, sourceURLs:[url])
let payload = try JSONEncoder().encode(["url":url, "text":"Example"])
var read = AgentReceipt(tool:"web_read", output:String(decoding:payload,as:UTF8.self), verified:true, sourceURLs:[url])
precondition(LabDeliverySource.sources([search,read],excluding:[read.id]).map(\.receipt)==[search.id])
let quote = LabDeliverySource(id:"review",receipt:read.id,url:URL(string:url)!,read:true,excerpt:"16 GB til 5.499 kr. den 12-04-2026. https://example.org/800")
precondition(quote.unmatchedFigures(in:"1. 16 GB til 5.499 DKK den 12-04-2026 \(url)").isEmpty)
precondition(quote.unmatchedFigures(in:"32 GB til 5.499 kr. den 13-04-2026 \(url)") == ["32 GB","13-04-2026"])
precondition(quote.unmatchedFigures(in:"800 \(url)") == ["800"])
precondition(quote.unmatchedFigures(in:"128 GB uden kilde").isEmpty)
precondition(quote.unmatchedFigures(in:"800 \(url) \(url)b").isEmpty)
let sources = LabDeliverySource.sources([search,read])
precondition(sources.map(\.read) == [false,true])
precondition(sources[0].citations(in:"A \(url)\nB \(url)b\nC \(url) \(url)b") == ["A \(url)"])
read.verified = false
precondition(LabDeliverySource.sources([read]).isEmpty)
read.verified = true
read.sourceURLs = ["https://example.org/different"]
precondition(LabDeliverySource.sources([read]).isEmpty)
precondition(LabWeb.url("javascript:alert(1)") == nil)
let text = "Titel\nens\nens\nü\n"
var doc = LabDeliveryPackage.Document(receipt: UUID(), original:text, working:text)
doc.replace(line:2, with:"rettet")
precondition(doc.working == "Titel\nens\nrettet\nü\n" && doc.original == text)
let pack = LabDeliveryPackage(task:UUID(), revision:2, previousAnswer:"before", answer:"after", documents:[doc], sources:sources, checks:[], manualTestLog:"fixture")
let data = try JSONEncoder().encode(pack)
let result = try JSONDecoder().decode(LabDeliveryPackage.self,from:data)
precondition(result.documents[0].working == doc.working && result.sources[1].receipt == read.id && result.manualTestLog == "fixture")
let cases = LabDeliveryPackage.verify(answer:"Hej",documents:[],expected:"Hej\nhej",forbidden:"Nej\nHej")
precondition(cases.map { $0.hasPrefix("Bestået") } == [true,false,true,false])
print("Delivery model OK")
'''
subprocess.run(["docker","run","--rm","--pull","never","--network","none","-i","swift:6.2.1","swift","-"],
               input=(model.replace("import PhoneAgentCore", stub)+test).encode(), check=True)
