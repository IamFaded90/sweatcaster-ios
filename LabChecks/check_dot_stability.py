"""Run selected production Swift functions against synthetic fixtures. No iOS app build."""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
def part(path, first, last):
    src = (root / path).read_text(encoding="utf-8")
    a = src.index(first)
    return src[a:src.index(last, a)]

core = "Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentToolDiscovery.swift"
code = """
import Foundation
import Glibc
enum ArcadeError: Error { case invalidFile, missingFile }
""" + part("App/ArcadeCatalog.swift","struct ArcadeNamedSave:", "struct ArcadeCheat:") + """
// Exercise the real metadata read and deletion, directing all paths into the fixture.
struct Slots {
    let dir:URL
    typealias NamedSaveInfo = ArcadeNamedSave
    func gameFolder(_ id:UUID) throws -> URL { dir }
    func namedSaves(_ id:UUID) throws -> [NamedSaveInfo] { try namedSaveMetadata(in:dir) }
    static func writeAsset(_ data:Data,to url:URL) throws { try data.write(to:url,options:.atomic) }
""" + part("App/ArcadeLibrary.swift","private func namedSaveMetadata", "private func namedSave(") + """
""" + part("App/ArcadeLibrary.swift","func deleteNamedSave(","/// Kaldes af spilleren efter") + """
}

enum ArcadeFilePolicy {
""" + part("App/ArcadeCatalog.swift","static func isLeaf","static func isSafeArchivePath") + """
}
actor ArcadeStorage {
""" + part("App/ArcadeLibrary.swift","nonisolated static func stateStamp(in folder: URL, fileName:", "private nonisolated static func regularDirectory") + """
}
""" + part("App/CodeBotTabs.swift","struct CodeBotTabContent:", "/// A single bounded") + """
enum AppDiagnostics { static func record(_ error: Error) {} }
struct Backup {
    enum Failure: Error { case rollbackFailed }
""" + part("App/BackupService.swift","private struct Change","private let defaults").replace("private struct","struct") + """
""" + part("App/BackupService.swift","private func apply(_ changes:", "\n}").replace("private func","func") + """

""" + part("App/BackupService.swift", "private func merge<Item>", "private func validate(").replace("private func","func") + """
}
""" + part("App/PhoneFilmHistory.swift","enum PhoneFilmHistory", "static func latestOverall") + """
}
""" + (root/"App/PhoneFilmContext.swift").read_text(encoding="utf-8") + """
""" + part("App/MusicTrack.swift","struct MusicTrack:", "static func importName") + """
}
""" + part("App/MusicPlaybackSnapshot.swift","struct MusicPlaybackSnapshot:", "var valid:") + """
}
enum Catalog {
    enum Failure: Error { case badResponse }
""" + part("App/MusicCatalog.swift","    static func tracks(in html: String) throws -> [MusicTrack] {\n","    func audio(_ track:") + """
}
""" + part("App/AssistantWorkingContext.swift","struct AssistantWorkingContext:", "struct AssistantContextLedger:") + """
""" + part("Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentContinuation.swift","public static func isIndependentGreeting", "\n    }").replace("public static func","func") + """
}
enum PhoneAgentError: Error { case invalid(String) }
public struct AgentRecord {
    struct Receipt { var id:UUID; var tool:String; var verified:Bool; var output:String }
    var deletedResults:Set<UUID> = []
    var revisionReceiptStart:Int? = nil
    var receipts:[Receipt] = []
    typealias AgentReceipt = Receipt
""" + part("Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentRecord.swift","public var currentReceipts:", "\n").replace("public var","var") + """
}
""" + (root/"Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/AgentDestination.swift").read_text(encoding="utf-8") + """
enum AgentToolDiscovery {
""" + part(core, "public static func asksAboutCalendarTools", "/// Shared by the phone's help lookup") + """
}
enum AgentToolCatalog {
""" + part(core, "public static let reminderTitleLimit", "\n") + """
}
""" + part("App/PhoneAgentTools.swift","static func required(", "static func date(").replace("static func required","func required") + r"""
var checks = 0
func check(_ value: Bool, _ name: String) {
    guard value else { fatalError(name) }
    checks += 1
    print("ok", name)
}
let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
let names = ["live","b1","b2","b3"]
func file(_ name:String) -> URL { dir.appendingPathComponent(name) }
func contents() throws -> [Data] { try names.map {try Data(contentsOf:file($0))} }
for name in names { try Data(name.utf8).write(to:file(name)) }
let before = try contents()
func rotate(_ fail:Bool) throws {
    try ArcadeStorage.rotateBackups(in:dir, stateFile:"live",backupFile:{"b\($0)"},stagedState:file("next")) {
        if fail { throw ArcadeError.invalidFile }
    }
}
try Data().write(to:file("next"))
check((try? rotate(false)) == nil, "empty save rejected")
check(try contents() == before,"old slots intact")
try Data("new".utf8).write(to:file("next"))
check((try? rotate(true)) == nil,"injected install failure")
check(try contents() == before,"all 4 slots restored byte for byte")
try rotate(false)
check(try contents() == ["new","live","b1","b2"].map{Data($0.utf8)},"successful rotation")
let first = CodeBotTab(id:UUID(),page:.init(title:"one",summary:"test",html:"<body>1</body>"))
let next = CodeBotTab(id:first.id,page:.init(title:"two",summary:"test",html:"<body>2</body>"))
let extra = CodeBotTab(id:UUID(),page:first.page)
let installed = CodeBotInstalledTab(next,replacing:.init(first))
let encoder = JSONEncoder(), decoder = JSONDecoder()
let original = try encoder.encode([installed])
let legacy = try decoder.decode([CodeBotInstalledTab].self,from:encoder.encode([first,extra]))
check(legacy[0].previous == nil && legacy[0].current == first,"prior archive format")
let merged = Backup().merge([installed],legacy,by:\.id)
check(merged.count == 2 && merged.first?.recovery == first && merged.first?.current == next,"merge keeps local change and undo")
check(try decoder.decode([CodeBotInstalledTab].self,from:original) == [installed],"rollback snapshot")
let defaults = UserDefaults(suiteName: UUID().uuidString)!
func record(_ episode:String, _ pos:Double, _ ts:Double, explicit:Bool = false, confirmed:Bool = true) {
    PhoneFilmResume.remember(.init(filmID:"F",title:"test",episodeID:episode,playerID:"A",position:pos,confirmed:confirmed,updated:Date(timeIntervalSince1970:ts)),explicitSeek:explicit,defaults:defaults)
}
func saved(_ episode:String) -> Double? {
    PhoneFilmResume.latest(filmID:"F",episodeID:episode,defaults:defaults)?.position
}
record("1",100,1)
record("2",90,2)
record("1",2,3)
check(saved("1") == 100,"ignore spurious reset")
record("1",2,4,explicit:true)
check(saved("1") == 2 && saved("2") == 90,"confirmed rewind is episode-specific")
record("1",120,3)
record("1",30,5,explicit:true,confirmed:false)
check(saved("1") == 2,"ignore late and unconfirmed callbacks")
let context = PhoneFilmContext(id:"session",title:"test",position:24,resumeID:"F1")
check(!context.stillApplies(to:.init(id:"session",title:"test",position:30,resumeID:"F2")),"episode switch")
check(!context.stillApplies(to:.init(id:"later",title:"test",position:30,resumeID:"F1")),"different session")
let tracks = ["B","A","A","C"].map{MusicTrack(id:$0,title:$0,artist:"test")}
let shuffled = MusicPlaybackSnapshot(queue:tracks,index:1,position:23,repeats:false,originalOrder:["A","B","D","A"])
let reopened = try decoder.decode(MusicPlaybackSnapshot.self,from:encoder.encode(shuffled))
check(MusicPlaybackSnapshot.originalQueue(reopened.originalOrder!,from:reopened.queue).map(\.id) == ["A","B","A","C"],"unshuffle after reopen with duplicates and edits")
for n in [160,161,500] {
    let title = String(repeating:"Ø",count:n)
    check(((try? required(["title":title],"title",max:AgentToolCatalog.reminderTitleLimit)) != nil) == (n == 160),"title \(n)")
}
check(AgentToolDiscovery.asksAboutToolsOnly("Hvad kan du med min kalender?"),"help is not a read")
check(!AgentToolDiscovery.asksAboutToolsOnly("Hvad kan du med min kalender? Vis mine aftaler."),"compound request")
check(!AgentToolDiscovery.asksAboutToolsOnly("Hvad har jeg i min kalender?"),"real calendar request")
let backup = Backup()
var storedTabs = [installed]
let changes: [Backup.Change] = [
    .init(apply: {storedTabs = merged},undo: {storedTabs = try decoder.decode([CodeBotInstalledTab].self,from:original)}),
    .init(apply: {throw ArcadeError.invalidFile},undo: {})
]
check((try? backup.apply(changes)) == nil && storedTabs == [installed] && storedTabs.first?.recovery == first, "write failure restores previous tab and undo")
PhoneFilmHistory.remember("A",context:context,defaults:defaults)
let later = PhoneFilmContext(id:"another",title:"test",position:35,resumeID:"F1")
PhoneFilmHistory.remember("B",context:later,defaults:defaults)
let another = PhoneFilmContext(id:"another",title:"test",position:35,resumeID:"F2")
check(PhoneFilmHistory.seen(through:another,defaults:defaults).isEmpty,"no dialogue from previous episode")
check(PhoneFilmHistory.seen(through:later,defaults:defaults).contains("A"),"dialogue survives new session")
check(!PhoneFilmHistory.seen(through:context,defaults:defaults).contains("B"),"rewind hides later dialogue")
check((try? Catalog.tracks(in:"ytInitialData = {\"unknown\":true}")) == nil,"unknown page is an error")
check(try Catalog.tracks(in:"ytInitialData = {\"messageRenderer\":{\"text\":{\"simpleText\":\"Ingen resultater\"}}}").isEmpty,"confirmed empty catalog")
check(try Catalog.tracks(in:"ytInitialData = {\"videoRenderer\":{\"videoId\":\"abc12345678\",\"title\":{\"simpleText\":\"Demo\"}}}").count == 1,"one catalog result")
let owner = UUID()
let contextChoice = AssistantWorkingContext(id:"doc",kind:.document,title:"Prøve",fields:[.init(name:"owner",value:owner.uuidString)])
let longText = String(repeating:"Ø",count:1990)
check(AssistantWorkingContext.checkedMessage(longText,context:nil,owner:owner) == longText,"draft fits alone")
check(AssistantWorkingContext.checkedMessage(longText,context:contextChoice,owner:owner) == nil,"context would go missing")
check(AssistantWorkingContext.checkedMessage("Læs",context:contextChoice,owner:owner)?.contains("Prøve") == true,"selected context included")
check(AssistantWorkingContext.checkedMessage("Læs",context:contextChoice,owner:UUID()) == nil,"different owner")
check(AssistantWorkingContext.checkedMessage(String(repeating:"a\u{0301}",count:1001),context:nil,owner:owner) == nil,"unicode limit")
check(isIndependentGreeting("Hej!",hasSharedMaterial:false),"greeting")
check(!isIndependentGreeting("Hej. Find min mail",hasSharedMaterial:false),"compound message")
let slot = ArcadeNamedSave(id:UUID(),name:"game",createdAt:.now,updatedAt:.now,locked:true)
let slotFiles = [slot.stateFileName,slot.thumbnailFileName] + (1...3).map(slot.backupFileName)
for name in slotFiles { try Data(name.utf8).write(to:file(name)) }
let metadata = try encoder.encode([slot])
try metadata.write(to:file("slots.json"))
do {
    _ = try Slots(dir:dir).deleteNamedSave(UUID(),saveID:slot.id)
    fatalError("locked slot was deleted")
} catch ArcadeError.invalidFile {}
check(try Data(contentsOf:file("slots.json")) == metadata,"locked slot kept metadata")
check(try slotFiles.allSatisfy{try Data(contentsOf:file($0)) == Data($0.utf8)},"locked save, thumbnail and backups kept")
let dest = AgentDestination(calendarID:"ID",sourceID:"src",calendarName:"Demo",sourceName:"Local")
let fields = try decoder.decode([String:String].self,from:encoder.encode(dest))
let lookup = UUID()
var recordState = AgentRecord(receipts:[.init(id:lookup,tool:"reminder_list",verified:true,output:String(decoding:try encoder.encode(AgentDestination.Snapshot(summary:"sample",destinations:[dest])),as:UTF8.self))])
func validDestination() -> Bool { (try? AgentDestination.validated(fields,task:recordState,readTool:"reminder_list")) == dest }
check(validDestination(),"verified destination")
recordState.deletedResults.insert(lookup)
check(!validDestination(),"removed receipt")
recordState.deletedResults = []
recordState.revisionReceiptStart = 1
check(!validDestination(),"receipt belongs to old revision")
recordState.revisionReceiptStart = nil
recordState.receipts[0].verified = false
check(!validDestination(),"failed lookup")
print("Passed",checks)
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=code.encode(),check=True)
