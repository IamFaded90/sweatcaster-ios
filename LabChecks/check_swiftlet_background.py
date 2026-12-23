from pathlib import Path
import re, subprocess
src=Path('EngineLab/LabMoEPack.swift').read_text(encoding='utf8')
view=Path('EngineLab/LabMoEView.swift').read_text(encoding='utf8')
entries=re.findall(r'\("([^"]+)", (\d+), "([a-f0-9]{64})"\)',src)
assert len(entries)==len(set(x[0] for x in entries))==49
print('Manifest',len(entries),sum(int(x[1]) for x in entries))
assert 'sessionSendsLaunchEvents = true' in src and 'URLSessionConfiguration.background' in src
assert 'download.pause()' in view and 'download.remove()' in view and 'LabMoEPack.download' not in view
assert 'SwiftletTransfer.shared.restore(completionHandler)' in Path('EngineLab/LabDownloads.swift').read_text(encoding='utf8')
# Substitute platform APIs only. No network, app build, or live files.
code='''import Foundation
import FoundationNetworking
extension Notification.Name { static let labModelInstalled = Notification.Name("test") }
enum LabVoiceFailure:Error { case busy }
enum PhoneModelError:Error { case invalidBundle }
@MainActor enum LabVoiceGate { static let busy=false }
enum LabMoEPack {
 @MainActor static var changing=false
 static let staging=URL(fileURLWithPath:"/tmp/partial")
 static let sourceURL=URL(string:"https://example.invalid/")!
 static let files:[(String,Int64,String)]=[("test.bin",4,"")]
 static let installedFiles=false
 static let packageBytes:Int64=4
 static func removeLocal() throws {}
 static func verifyPackage() throws {}
}
''' + src[src.index('@MainActor final class SwiftletTransfer'):].split('#endif')[0]
code=code.replace('ObservableObject, ','').replace('@Published ','').replace('URLSessionConfiguration.background(withIdentifier:Self.identifier)','URLSessionConfiguration.ephemeral').replace('c.sessionSendsLaunchEvents = true','')
code=code[:code.index('            if let free')] + code[code.index('            mode = "run"'):]
code+='''\n@MainActor func probe() async throws {
 let transfer=SwiftletTransfer.shared
 transfer.restore()
 precondition(!transfer.busy && !transfer.running)
 transfer.pause()
 try transfer.remove()
 precondition(transfer.bytes==0 && transfer.message.isEmpty)
 var completed = 0
 transfer.restore { completed += 1 }
 precondition(transfer.busy)
 transfer.restore { completed += 1 }
 transfer.urlSessionDidFinishEvents(forBackgroundURLSession:URLSession.shared)
 transfer.urlSessionDidFinishEvents(forBackgroundURLSession:URLSession.shared)
 precondition(completed == 2)
 while transfer.busy { await Task.yield() }
 UserDefaults.standard.set("verify",forKey:"swiftlet.transfer.state.v1")
 let restored = SwiftletTransfer()
 restored.restore()
 while restored.busy { await Task.yield() }
 precondition(!restored.running && restored.message.contains("afbrudt"))
 precondition(UserDefaults.standard.string(forKey:"swiftlet.transfer.state.v1") == "pause")
 try FileManager.default.createDirectory(at:LabMoEPack.staging,withIntermediateDirectories:true)
 try Data([1,2,3,4]).write(to:LabMoEPack.staging.appendingPathComponent("test.bin"))
 UserDefaults.standard.set("run",forKey:"swiftlet.transfer.state.v1")
 let legacy = SwiftletTransfer()
 legacy.restore()
 while legacy.busy { await Task.yield() }
 precondition(!legacy.running && legacy.bytes == 4 && legacy.message.contains("Alle filer"))
 precondition(UserDefaults.standard.string(forKey:"swiftlet.transfer.state.v1") == "pause")
 print("PASS legacy complete staging preserved and paused")
 print("PASS interrupted verification does not auto-restart")
 print("PASS isolated lifecycle, late background wake after removal, callbacks exactly once")
}
try await probe()
'''
subprocess.run(['docker','run','--rm','--network','none','--pull','never','-i','swift:6.2.1','swift','-swift-version','6','-'],input=code.encode(),check=True)
