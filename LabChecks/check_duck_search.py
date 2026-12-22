from pathlib import Path
import subprocess
root=Path(__file__).resolve().parents[1]
s=(root/'EngineLab/LabWeb.swift').read_text(encoding="utf-8")
soup = root/'.build/engine-lab/SwiftSoup'
assert subprocess.check_output(['git','-C',str(soup),'rev-parse','HEAD']).decode().strip() == '55eb40465437a832f1d1c8b633fae1ee4adac5f4'
probe = '''import Foundation
import FoundationNetworking
import SwiftSoup
enum LabWeb {
''' +s[s.index('    struct Page {'):s.index('    /// Web104')]+s[s.index('    struct Recent {'):s.index('    private static func duckSearch')]+'''    #endif
''' +s[s.index('    static func firstAvailable'):s.index('    static func phoneSearch')]+r'''
}
func hit(_ url:String) -> String {
    "<div class='result'><a class='result__a' href='\(url)'>Laptop</a><a class='result__snippet'>16 GB · 500 kr.</a></div>"
}
let html = hit("//duckduckgo.com/l/?uddg=https%3A%2F%2Fexample.org%2Fa") + hit("https://example.org/a") + hit("https://example.org/b") + hit("https://example.dk/c") + hit("http://localhost") + hit("https://127.0.0.1") + hit("https://test.local/") + hit("https://example.net/login")
let pages = try LabWeb.duckPages(Data(html.utf8))
precondition(pages.count == 3 && pages[1].url.host == "example.dk")
precondition((try? LabWeb.duckPages(Data("anomaly.js".utf8))) == nil)
let owner = UUID(), thread = UUID()
var cache = LabWeb.Recent()
cache.remember(pages,owner:owner,thread:thread,query:"test",exa:true,reader:true)
precondition(cache.lookup(owner:owner,thread:thread,query:"test",exa:true,reader:true)?.count == 3)
precondition(cache.lookup(owner:owner,thread:thread,query:"test",exa:false,reader:true) == nil)
precondition(cache.lookup(owner:UUID(),thread:thread,query:"test",exa:true,reader:true) == nil)
let response = try await LabWeb.firstAvailable({ throw LabWeb.WebFailure.unavailable },backup:{ pages })
precondition(response.count == 3)
do {
    _ = try await LabWeb.firstAvailable({throw CancellationError()},backup:{fatalError()})
    fatalError()
} catch is CancellationError {}
print("PASS SwiftSoup links, deduplication, separate domains, challenge, privacy, cache scope, fallback and cancellation")
'''
cmd = 'cat >/tmp/check.swift && dir=$(swift build --show-bin-path) && swiftc -I "$dir/Modules" /tmp/check.swift "$dir"/SwiftSoup.build/*.o -o /tmp/check && /tmp/check'
subprocess.run(['docker','run','--rm','--network','none','--pull','never','-i','-v',str(soup)+':/src','-w','/src','swift:6.2.1','bash','-c',cmd],input=probe.encode(),check=True)