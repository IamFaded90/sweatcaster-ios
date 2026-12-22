from pathlib import Path
import subprocess, json, sys
root=Path(__file__).resolve().parents[1]
src=(root/'EngineLab/LabChat.swift').read_text('utf8')
code=src[src.index('private enum LabHistoryScope'):src.index('@MainActor final class LabChat:')]
assert 'return LabPCResponse.text(answer' in src
assert 'pcID == nil, approved == nil, searchExa' in src
assert 'link.id == pcLink' in src
assert 'self.pcReply(pcID' in src and 'pcReply(item.model' in src
sample=sys.stdin.read() if '--stdin' in sys.argv else '```json\n{"ok":true}\n```'
swift='import Foundation\nstruct AgentRecord { let model:String; let cloudProvider:String? }\n'+code+'\nlet sample='+json.dumps(sample.strip())+r"""
let result = LabPCResponse.text(sample,structured:true)
let object = try! JSONSerialization.jsonObject(with: Data(result.utf8)) as! [String:Bool]
precondition(object["ok"] == true)
precondition(LabPCResponse.text(sample,structured:false)==sample)
for bad in ["```json\n{}\n```\nmore", "```json\nnot json\n```", "```json\n{}{}\n```", "```json\n[]\n```"] {
    precondition(LabPCResponse.text(bad,structured:true)==bad)
}
let rows = [AgentRecord(model:"pc:a",cloudProvider:nil),AgentRecord(model:"pc:b",cloudProvider:nil),AgentRecord(model:"pc:a",cloudProvider:"test"),AgentRecord(model:"iphone",cloudProvider:nil)]
precondition(LabHistoryScope.matching(rows,model:"pc:a",provider:nil).count == 1)
print("PASS PC history isolation and structured response handling")
"""
subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1","swift","-"],input=swift.encode(),check=True)
