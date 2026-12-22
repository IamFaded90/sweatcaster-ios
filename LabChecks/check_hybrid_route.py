from pathlib import Path
import subprocess
root = Path(__file__).resolve().parents[1]
def read(n):
    return (root/n).read_text(encoding="utf8")
flash = read("EngineLab/Runtime/Sources/FadedAILlamaRuntime/FlashMoEPhone.swift")
gguf = read("App/GGUFPhoneRuntime.swift")
budget = read("App/PhoneMemoryBudget.swift")
policy = read("EngineLab/LabPolicy.swift")
def between(s,a,b):
    start=s.index(a)
    return s[start:s.index(b,start)]
swift = """import Foundation
enum FlashMoEPhone {
    enum Failure:Error {case memory}
""" + between(flash,"    public static let minimumMiB","    public static func stream").replace("private static func","static func") + """
}
enum PhoneMemoryBudget {
    static func ggufRequiredMiB(bytes:Int64,filename:String,taskMode:Bool)->UInt64 {taskMode ? 555 : 444}
""" + between(budget,"    enum Fit:", "    @MainActor static func assess") + """
}
struct Model {
    enum Format { case gguf, swiftletHeretic35 }
    let format: Format
    let bytes:Int64 = 46_900_000_000
    let url = URL(fileURLWithPath:"/test")
""" + between(gguf,"    func requiredMemoryMiB","    var contextWindow") + """
}
let pack = Model(format:.swiftletHeretic35)
let normal = Model(format:.gguf)
for task in [true,false] {
    precondition(normal.requiredMemoryMiB(taskMode:task) == (task ? 555 : 444))
    let floor = pack.requiredMemoryMiB(taskMode:task) * 1048576
    precondition(floor == 3221225472)
    for available in [floor-1,floor,floor+1,2*floor] {
        let fit = PhoneMemoryBudget.assess(required:floor,physical:8589934592,available:available).fit
        let cache = try? FlashMoEPhone.expertCacheGiB(availableBytes:available)
        precondition((fit == .unavailable) == (cache == nil))
        if let cache { precondition((0.4...0.6).contains(cache)) }
    }
}
print("PASS hybrid RAM boundary, cache and GGUF routing")
"""
assert "LabMoEPack.complete(model.url)" in policy
pack = read("EngineLab/LabMoEPack.swift")
swift += "enum TestPack {\n" + between(pack,"    static func complete","    static var fileCount").replace(" = files)",")") + """
}
let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
defer { try? FileManager.default.removeItem(at:dir) }
let entries:[(String,Int64,String)] = [("model",3,"")]
func complete() -> Bool { TestPack.complete(dir,entries:entries) }
precondition(!complete())
try Data().write(to:dir.appendingPathComponent(".verified-v1"))
precondition(!complete())
let file = dir.appendingPathComponent("model")
try Data([1]).write(to:file)
precondition(!complete())
try Data([1,2,3]).write(to:file)
precondition(complete())
print("PASS missing marker, missing file, partial and complete package")
"""
assert "LabMoEPack.chatModels.first" in policy and "item.cloudProvider == nil" in policy
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=swift.encode(),check=True)
