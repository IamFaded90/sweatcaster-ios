from pathlib import Path
import subprocess
root = Path(__file__).resolve().parents[1]
src = (root/'EngineLab/LabPrivateImages.swift').read_text(encoding='utf8')
view = (root/'EngineLab/LabView.swift').read_text(encoding='utf8')
assert 'if let kind = LabMediaKind.detect(chat.draft)' in view
assert 'LabPrivateImages(figure:figure, initialPrompt:request.text, saveResult:saveResult)' in src
code = 'import Foundation\n' + src[src.index("enum LabMediaKind"):src.index("struct LabMediaRequest")]
code += """
let cases: [(String,LabMediaKind?)] = [
("Lave et billede af en abe",.picture),("Lav et billede af et hus",.picture),
("Kan du lave en kort video om havet?",.video),("Generér en sang om sommer",.song),
("Lav musik til min film",.song),("Create an image of a lake",.picture),
("Tegn en kat",.picture),("Lav en video",.video),
("Hvordan laver jeg en sang?",nil),("Lav en sangtekst",nil),
("Lav en plan for en video",nil),("Lav ikke et billede",nil),
("Er det et billede?",nil),("Hvad koster en video?",nil)]
for (input,expected) in cases { precondition(LabMediaKind.detect(input) == expected,input) }
print("PASS",cases.count,"Swift routing cases")
"""
code += src[src.index("struct LabSavedMedia:"):src.index("extension LabSavedMedia")]
code += src[src.index("struct LabMediaArchive:"):src.index("private struct LabMediaExport")]
code += """
func probe() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? fm.removeItem(at:root) }
    let a = LabMediaArchive(root:root,owner:UUID(),thread:UUID())
    let b = LabMediaArchive(root:root,owner:a.owner,thread:UUID())
    let c = LabMediaArchive(root:root,owner:UUID(),thread:a.thread)
    func insert(_ archive:LabMediaArchive,_ k:LabMediaKind) throws -> LabSavedMedia {
        let v = LabSavedMedia(id:UUID(),owner:archive.owner,thread:archive.thread,created:Date(),prompt:"Blå sø",kind:k)
        let bytes = Data([1,2,3,4])
        let tmp = try archive.stage(v,data:bytes)
        let before = try archive.list()
        precondition(!before.contains(v))
        try archive.commit(v,staged:tmp)
        let read = try Data(contentsOf:archive.file(v)!)
        precondition(read == bytes)
        return v
    }
    let pic = try insert(a,.picture)
    let movie = try insert(a,.video)
    let song = try insert(a,.song)
    let other = try insert(b,.song)
    let foreign = try insert(c,.picture)
    let reopened = LabMediaArchive(root:root,owner:a.owner,thread:a.thread)
    let rows = try reopened.list()
    precondition(rows.map{$0.id} == [pic.id,movie.id,song.id])
    precondition(rows.map{$0.filename} == ["Billede.png","Video.mp4","Sang.wav"])
    precondition(b.file(pic) == nil && c.file(pic) == nil)
    do { try b.delete(pic); fatalError() } catch {}
    do { _ = try a.stage(pic,data:Data()); fatalError() } catch {}
    let duplicate = try a.stage(pic,data:Data([99]))
    defer { try? fm.removeItem(at:duplicate) }
    do { try a.commit(pic,staged:duplicate); fatalError() } catch {}
    let copy = root.appendingPathComponent("export.mp4")
    try fm.copyItem(at:a.file(movie)!,to:copy)
    try a.delete(movie)
    let kept = try a.list()
    precondition(kept.count == 2 && fm.fileExists(atPath:copy.path) && !fm.fileExists(atPath:a.file(movie)!.path))
    try a.purge(allThreads:false)
    let empty = try a.list()
    precondition(empty.isEmpty && fm.fileExists(atPath:b.file(other)!.path))
    try b.purge(allThreads:true)
    precondition(!fm.fileExists(atPath:b.file(other)!.path) && fm.fileExists(atPath:c.file(foreign)!.path))
    print("PASS staging, reopen, formats, bot/thread isolation, empty/duplicate rejection, export copy, deletion and purge")
}
try probe()
"""
cmd=['docker','run','--rm','--network','none','--pull','never','-i','swift:6.2.1']
subprocess.run(cmd+['swift','-swift-version','6','-'],input=code.encode(),check=True)
for source in (src,view,*[(root/"EngineLab"/name).read_text(encoding="utf8") for name in ("LabChat.swift","LabDeliveryView.swift","LabSession.swift")]):
    subprocess.run(cmd+['swiftc','-frontend','-parse','-target','arm64-apple-ios18.0','-'],input=source.encode(),check=True)
print("PASS Swift syntax, not an iOS build")
