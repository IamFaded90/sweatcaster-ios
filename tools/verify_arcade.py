"""Validate native Delta project references against the pinned upstream projects."""
from pathlib import Path
import json
import re

def verify_arcade_projects(root, rows):
    root = Path(root)
    skin = root / "Dependencies/Delta/Cores/DeltaCore/DeltaCore/Model/ControllerSkin.swift"
    assert skin.exists(), "Run python tools/prepare_arcade.py before checking/building."
    assert "try Archive(url: fileURL, accessMode: .read, pathEncoding: nil)" in skin.read_text(encoding="utf-8"), "Delta ZIPFoundation compatibility patch missing."
    assert "import ArcadeZIPFoundation" in skin.read_text(encoding="utf-8"), "Delta archive import is not isolated from DrawThings."
    assert "import ArcadeZIPFoundation" in (root / "App/ArcadeLibrary.swift").read_text(encoding="utf-8")
    zip_project = root / "Dependencies/Delta/Cores/DeltaCore/External/ZIPFoundation/ZIPFoundation.xcodeproj/project.pbxproj"
    zip_source = zip_project.read_text(encoding="utf-8")
    assert zip_source.count("PRODUCT_MODULE_NAME = ArcadeZIPFoundation;") == 2
    assert zip_source.count("PRODUCT_NAME = ArcadeZIPFoundation;") == 2
    assert "path = ArcadeZIPFoundation.framework;" in zip_source
    delta = root / "Dependencies/Delta/Cores/DeltaCore/DeltaCore.xcodeproj/project.pbxproj"
    assert "path = ArcadeZIPFoundation.framework;" in delta.read_text(encoding="utf-8")
    melon = root / "Dependencies/Delta/Cores/MelonDSDeltaCore/MelonDSDeltaCore.xcodeproj/project.pbxproj"
    assert melon.read_text(encoding="utf-8").count('"EXCLUDED_SOURCE_FILE_NAMES[sdk=iphonesimulator*][arch=x86_64]" = "ARMJIT*.cpp ARMJIT*.S ARM_InstrInfo.cpp Arm64Emitter.cpp";') == 2, "Delta Intel interpreter compatibility patch missing."
    manifest = json.loads((root / "tools/arcade-projects.json").read_text(encoding="utf-8"))
    external_ids = set()
    for item in manifest:
        file = root / item["project"] / "project.pbxproj"
        assert file.exists(), "Run python tools/prepare_arcade.py before checking/building the Xcode project."
        source = file.read_text(encoding="utf-8")
        for field in ("target", "product"):
            value = item[field]
            assert re.search(r'^\s*"?' + re.escape(value) + r'"?(?: /\*[^\n]*?\*/)? = \{', source, re.M), (item["project"], value)
            external_ids.add(value)
        project_refs = [key for key, row in rows.items() if f'path = {item["project"]};' in row]
        assert len(project_refs) == 1, item["project"]
        for field, kind in (("target", 1), ("product", 2)):
            value = item[field]
            proxies = [key for key, row in rows.items() if "isa = PBXContainerItemProxy;" in row
                       and f"containerPortal = {project_refs[0]};" in row and f"proxyType = {kind};" in row
                       and re.search(r'remoteGlobalIDString = "?' + re.escape(value) + r'"?;', row)]
            assert len(proxies) == 1, (item["framework"], field)
        framework_ref, = [key for key, row in rows.items() if "isa = PBXReferenceProxy;" in row and f'path = {item["framework"]};' in row]
        links = [key for key,row in rows.items() if "isa = PBXBuildFile;" in row and f"fileRef = {framework_ref};" in row]
        assert len(links) == 2, item["framework"]
        assert any(key in rows["00000000000000000000001C"] for key in links), item["framework"]
        assert any(key in rows["42383F2947D9891EF2FA9671"] for key in links), item["framework"]
    return external_ids
