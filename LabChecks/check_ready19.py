"""Offline checks only. No app build, signing or push."""
from pathlib import Path
import subprocess
root=Path(__file__).resolve().parents[1]
def source(name):
    return (root/name).read_text(encoding="utf8")
def swift(code,*args):
    subprocess.run(["docker","run","--rm","--network","none","--pull","never","-i","swift:6.2.1",*args,"-"],input=code.encode(),check=True)
art=source("EngineLab/LabChatArtwork.swift")
model=art[art.index("extension GGUFPhoneModel {"):]
swift("""import Foundation
struct GGUFPhoneModel {
 enum Format { case gguf, swiftletHeretic35 }
 let name:String
 let format:Format
}
""" +model+"""
for (name,expected) in [("Qwen3.5-9B-UD-IQ3_XXS","Hurtig · Qwen 9B"), ("Qwen-19B","Qwen-19B"),("Anden","Anden")] {
 precondition(GGUFPhoneModel(name:name,format:.gguf).chatName == expected)
}
precondition(GGUFPhoneModel(name:"Test",format:.swiftletHeretic35).chatName == "Intelligent · MoE 35B")
print("PASS model labels")
""","swift")
voice = source("EngineLab/LabVoice.swift")+"\n"+source("EngineLab/LabVoiceGate.swift")+"\n"+source("LabChecks/LabVoiceChecks.swift").replace("@main struct LabVoiceChecks","struct LabVoiceChecks")
swift(voice+"\ntry await LabVoiceChecks.main()\n","swift","-D","LAB_VOICE_GATE_CHECKS")
for name in ["LabChatArtwork","LabImageModel","LabNavigation","LabWeb"]:
    swift(source("EngineLab/"+name+".swift"),"swiftc","-frontend","-parse","-target","arm64-apple-ios18.0")
print("PASS additional source syntax")
