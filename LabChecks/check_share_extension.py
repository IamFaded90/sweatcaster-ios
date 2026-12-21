"""Offline project graph and single-slot tests; no project build or signing."""
from pathlib import Path
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory() as temp:
    dest = Path(temp)
    for path in ["Dependencies/ClonedVoiceRuntime/Package.resolved","Dependencies/PhoneAgentCore/Package.swift",
                 "EngineLab/project.py", "EngineLab/LabChatShortcut.swift", "docs/OffGridToolRouter-LICENSE.txt"]:
        (dest/path).parent.mkdir(exist_ok=True, parents=True)
        shutil.copyfile(root/path,dest/path)
    (dest/"App").mkdir()
    for source in (root/"App").glob("*.swift"):
        (dest/"App"/source.name).touch()
    for folder in ["Assets.xcassets","Mascot"]:
        (dest/"EngineLab"/folder).mkdir()
    shutil.copytree(root/"EngineLab/Share",dest/"EngineLab/Share")
    project = dest/"FadedEngine.xcodeproj"
    for flag in ["0","1","0"]:
        subprocess.run([sys.executable,str(dest/"EngineLab/project.py")], check=True,
                       env={**os.environ,"LAB_SHARE_EXTENSION":flag,"GOOGLE_IOS_CLIENT_ID":""})
        plist = plistlib.loads((dest/"EngineLab/Lab-Info.plist").read_bytes())
        assert plist["CFBundleDocumentTypes"][0]["LSItemContentTypes"] == ["public.plain-text","com.adobe.pdf"]
        assert plist["LSSupportsOpeningDocumentsInPlace"]
        graph = (project/"project.pbxproj").read_text(encoding="utf-8")
        assert graph.count('"com.kellyvv.phoneclaw"') == 2
        assert graph.count('isa = "PBXNativeTarget"') == 1 + int(flag)
        if flag == "0":
            assert not any(term in graph for term in ["appex","ShareController","LabSharedSlot","LAB_SHARE_EXTENSION","Host.entitlements"])
        else:
            assert "TestShare.appex" in graph and "LabSharedSlot.swift" in graph
            assert 'dstSubfolderSpec = 13' in graph
            info = plistlib.loads((project/"ShareInfo.plist").read_bytes())
            assert info["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.share-services"
            for name in ["Host","Share"]:
                ent = plistlib.loads((project/(name+".entitlements")).read_bytes())
                assert ent["com.apple.security.application-groups"] == ["group.com.kellyvv.phoneclaw.testshare"]
                assert ("com.apple.developer.kernel.increased-memory-limit" in ent) == (name == "Host")
print("Project variants OK")

source = (root/"EngineLab/Share/LabSharedSlot.swift").read_text(encoding="utf-8-sig")
# Substitute a temporary path for iOS-only App Group lookup.
source = source[:source.index("    static func location")] + source[source.index("    static func validate"):]
source += '''
let slot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
precondition((try? LabSharedSlot.validate("   ")) == nil)
precondition((try? LabSharedSlot.validate(String(repeating:"ø", count:32001))) == nil)
try LabSharedSlot.publish("første", to:slot)
do {
    try LabSharedSlot.publish("anden", to:slot)
    fatalError("pending draft overwritten")
} catch {}
let first = try LabSharedSlot.read(slot)
precondition(first == "første")
try FileManager.default.removeItem(at:slot)
try LabSharedSlot.publish("anden", to:slot)
let second = try LabSharedSlot.read(slot)
precondition(second == "anden")
print("Slot checks OK")
'''
subprocess.run(["docker","run","--rm","--pull","never","--network","none","-i","swift:6.2.1","swift","-"],
               input=source.encode(),check=True)
