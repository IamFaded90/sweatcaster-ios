"""Static Windows-friendly check of the delivered Xcode project wiring."""
from pathlib import Path
import json
import plistlib
import re
import xml.etree.ElementTree as ET

from verify_ipa import MUSE_SHEETS, MUSE_PORTRAITS, VILLAGE_REQUIRED
from tools.verify_dynamic_packages import references, verify_dynamic_packages, verify_test_dynamic_links
from tools.verify_arcade import verify_arcade_projects

root = Path(__file__).resolve().parent
project = root / "SweatCaster.xcodeproj"
pbx = (project / "project.pbxproj").read_text(encoding="utf-8")
rows = dict(re.findall(r"^\s*([0-9A-F]{24}) = \{ (isa = .*?) \};$", pbx, re.M))
assert len(rows) >= 35
external_ids = verify_arcade_projects(root, rows)
for ref in re.findall(r"\b[0-9A-F]{24}\b", pbx):
    assert ref in rows or ref in external_ids, ref
# App-level declarations shadow imported agent types, even in unrelated files.
# Check the combined namespaces that the portable package tests run separately.
def swift_types(directory, access):
    pattern = re.compile(
        rf"^(?:@[\w.]+ +)*{access}(?:(?:final|indirect|nonisolated) +)*"
        r"(?:enum|struct|class|actor|protocol|typealias) +(\w+)", re.M)
    return {name for path in directory.rglob("*.swift")
            for name in pattern.findall(path.read_text(encoding="utf-8"))}


core_types = swift_types(root / "Dependencies/PhoneAgentCore/Sources/PhoneAgentCore", r"(?:public|open) +")
expressions = root / "Dependencies/PhoneAgentCore/Sources/PhoneAgentCore/DanishExpressions.tsv"
assert expressions.is_file() and expressions.stat().st_size, "Missing DanishExpressions.tsv"
assert '.copy("DanishExpressions.tsv")' in (root / "Dependencies/PhoneAgentCore/Package.swift").read_text(encoding="utf-8")
assert "AgentChatIntent" in core_types, "PhoneAgentCore intent declaration missing"
for target in ("App", "Tests"):
    collisions = core_types & swift_types(root / target, r"(?:(?:internal|public|open) +)?")
    assert not collisions, f"{target} shadows PhoneAgentCore types: {sorted(collisions)}"

def source_members(target):
    phase_ids = references(target, "buildPhases")
    sources, = [rows[key] for key in phase_ids if "isa = PBXSourcesBuildPhase" in rows[key]]
    builds = references(sources, "files")
    members = [rows[key].split("fileRef = ", 1)[1].split(";", 1)[0] for key in builds]
    assert len(set(members)) == len(members), "Duplicate source in " + target.split("name = ")[1].split(";")[0]
    return set(members)


def source_group(folder):
    # Check both directions. Iterating disk files alone misses lost files in
    # a clean checkout, even when the project still compiles on a developer PC.
    group, = [row for row in rows.values() if "isa = PBXGroup;" in row and f"path = {folder};" in row]
    children = references(group, "children")
    refs = {ref: rows[ref].split("path = ", 1)[1].split(";", 1)[0].strip('"')
            for ref in children if "sourcecode.swift;" in rows[ref]}
    files = {path.name for path in (root / folder).glob("*.swift")}
    assert len(refs) == len(files) and set(refs.values()) == files, (
        f"{folder}: missing files {sorted(set(refs.values()) - files)}, "
        f"unreferenced files {sorted(files - set(refs.values()))} or duplicate references"
    )
    return set(refs)


app_configurations = [row for row in rows.values()
                      if "isa = XCBuildConfiguration;" in row and "PRODUCT_NAME = FadedAI;" in row]
assert len(app_configurations) == 2
for configuration in app_configurations:
    assert 'LD_RUNPATH_SEARCH_PATHS = ("$(inherited)", "@executable_path/Frameworks");' in configuration

scheme = ET.parse(project / "xcshareddata/xcschemes/SweatCaster.xcscheme")
for ref in scheme.findall(".//BuildableReference"):
    assert "PBXNativeTarget" in rows[ref.attrib["BlueprintIdentifier"]]
    assert ref.attrib["ReferencedContainer"] == "container:SweatCaster.xcodeproj"
assert len(scheme.findall(".//TestableReference")) == 1
extension_targets = [row for row in rows.values() if 'productType = "com.apple.product-type.app-extension"' in row]
assert len(extension_targets) == 3
assert {row.split("name = ", 1)[1].split(";", 1)[0] for row in extension_targets} == {"FadedAIWidgets", "FadedAIShare", "FadedAIBroadcast"}
extension_source = (root / "Widgets/FadedAIWidgets.swift").read_text(encoding="utf-8")
assert extension_source.count("ActivityConfiguration(") == 2
for kind, widget in (("RenderActivityAttributes", "RenderingWidget"), ("MusicIslandAttributes", "MusicIslandWidget")):
    assert extension_source.count(f"ActivityConfiguration(for: {kind}.self)") == 1
    assert f"{widget}()" in extension_source.split("@main struct FadedAIWidgets: WidgetBundle")[1]
assert "StaticConfiguration(" not in extension_source and "AppIntentConfiguration(" not in extension_source
assert {path.name for path in (root / "App").rglob("*.appiconset")} == {"AppIcon.appiconset"}

app_target, = [row for row in rows.values() if 'productType = "com.apple.product-type.application"' in row]
dynamic_products = verify_dynamic_packages(root, rows, app_target)
test_target, = [row for row in rows.values() if 'productType = "com.apple.product-type.bundle.unit-test"' in row]
shared_sources = source_group("Shared")
broadcast, = [ref for ref in shared_sources if "path = PhoneBroadcastConfiguration.swift;" in rows[ref]]
activity, = [ref for ref in shared_sources if "path = RenderActivityAttributes.swift;" in rows[ref]]
shared_by_folder = {
    "App": shared_sources, "Tests": set(), "Widgets": {activity},
    "BroadcastExtension": {broadcast}, "ShareExtension": {broadcast},
}
for folder, target in [("App", app_target), ("Tests", test_target)] + [
    ({"FadedAIWidgets": "Widgets", "FadedAIShare": "ShareExtension",
      "FadedAIBroadcast": "BroadcastExtension"}[row.split("name = ", 1)[1].split(";", 1)[0]], row)
    for row in extension_targets
]:
    expected = source_group(folder) | shared_by_folder[folder]
    actual = source_members(target)
    assert expected == actual, (
        f"{folder} has missing or misplaced sources: "
        + ", ".join(rows[key] for key in sorted(expected ^ actual))
    )

verify_test_dynamic_links(rows, test_target, (root / "Tests").glob("*.swift"), dynamic_products)
app_phases = [rows[phase] for phase in references(app_target, "buildPhases")]
resource_phase, = [row for row in app_phases if "isa = PBXResourcesBuildPhase" in row]
village_ref, = [key for key, row in rows.items() if "lastKnownFileType = folder;" in row and "path = Assets/Village;" in row]
village_build, = [key for key, row in rows.items() if f"fileRef = {village_ref};" in row]
assert village_build in resource_phase
mascot_ref, = [key for key, row in rows.items() if "lastKnownFileType = folder;" in row and "path = Mascots;" in row]
mascot_build, = [key for key, row in rows.items() if f"fileRef = {mascot_ref};" in row]
assert mascot_build in resource_phase, "Mascots missing from FadedAI resources"
mascots = root / "App" / "Mascots"
import re
gallery = (root / "App" / "FadedVisualRound.swift").read_text(encoding="utf-8").split("private enum YNExpression {", 1)[1].split("static func url", 1)[0]
expressions = re.findall(r'\("([a-z-]+)",\s*"', gallery)
assert len(expressions) == len(set(expressions)) == 28, "Check Young YN gallery entries"
media = mascots / "youngYN" / "udtryk"
for ext, count, magic in [("mp4", 24, b"ftyp"), ("webp", 10, b"WEBP")]:
    clips = list(media.glob("*." + ext))
    assert len(clips) == count, f"Missing Young YN {ext} files"
    for clip in clips:
        with clip.open("rb") as stream:
            assert clip.stem in expressions and magic in stream.read(12), clip
assert set(expressions) == {p.stem for p in media.iterdir() if p.suffix in (".mp4", ".webp")}, "Incomplete YN gallery"
for asset, dimensions in MUSE_SHEETS.items():
    with (mascots / asset).open("rb") as image:
        header = image.read(24)
    assert header[:8] == b"\x89PNG\r\n\x1a\n" and header[12:16] == b"IHDR", asset
    assert (int.from_bytes(header[16:20], "big"), int.from_bytes(header[20:24], "big")) == dimensions, asset
for asset in MUSE_PORTRAITS:
    with (mascots / asset).open("rb") as image:
        assert image.read(12)[8:12] == b"WEBP", asset
extension_phase, = [row for row in app_phases if 'name = "Embed App Extensions"' in row]
for product in ("FadedAIWidgets", "FadedAIShare", "FadedAIBroadcast"):
    product_ref, = [key for key, row in rows.items() if f"path = {product}.appex;" in row]
    product_build, = [key for key, row in rows.items() if f"fileRef = {product_ref};" in row]
    assert product_build in extension_phase

sharing_info = plistlib.loads((root / "ShareExtension/Info.plist").read_bytes())["NSExtension"]
assert sharing_info["NSExtensionPointIdentifier"] == "com.apple.share-services"
assert sharing_info["NSExtensionPrincipalClass"] == "$(PRODUCT_MODULE_NAME).FadedShareViewController"
rule = sharing_info["NSExtensionAttributes"]["NSExtensionActivationRule"]
assert all(kind in rule for kind in ("public.url", "public.image", "public.plain-text", "com.adobe.pdf"))
for path in ("App/FadedAI.entitlements", "ShareExtension/ShareExtension.entitlements", "BroadcastExtension/BroadcastExtension.entitlements"):
    entitlements = plistlib.loads((root / path).read_bytes())
    assert entitlements["com.apple.security.application-groups"] == ["group.dk.sweatcaster.ios.share"]
    memory_key = "com.apple.developer.kernel.increased-memory-limit"
    if path == "App/FadedAI.entitlements":
        assert entitlements.get(memory_key) is True, "Main app must request the increased memory limit when signed"
    else:
        assert memory_key not in entitlements, "Extensions must not request the model engine's memory entitlement"
    assert sum(f"CODE_SIGN_ENTITLEMENTS = {path};" in row for row in rows.values()) == 2
capture_info = plistlib.loads((root / "BroadcastExtension/Info.plist").read_bytes())["NSExtension"]
assert capture_info["NSExtensionPointIdentifier"] == "com.apple.broadcast-services-upload"
assert capture_info["RPBroadcastProcessMode"] == "RPBroadcastProcessModeSampleBuffer"
share_source, = [key for key, row in rows.items() if "path = FadedShareViewController.swift;" in row]
share_source_build, = [key for key, row in rows.items() if f"fileRef = {share_source};" in row]
share_sources, = [row for row in rows.values() if "isa = PBXSourcesBuildPhase" in row and share_source_build in row]
assert share_sources not in app_phases
village = root / "App/Assets/Village"
for path in VILLAGE_REQUIRED:
    assert (village / path).stat().st_size > 0, path
speaker = root / "Dependencies/SpeakerRuntime"
voice_package = (speaker / "Package.swift").read_text(encoding="utf-8")
assert '.copy("VoicePacks.json")' in voice_package and '"TTS"' in voice_package
packs = json.loads((speaker / "Sources/FadedAISpeakerRuntime/VoicePacks.json").read_text(encoding="utf-8"))
defaults = {"plapre": "ida", "supertonic": "F1", "pocket": "alba", "phonon": "en_us_Zoey"}
assert set(packs) == set(defaults)
for engine, pack in packs.items():
    assert pack["repository"] in ("FluidInference/supertonic-3-coreml", "FluidInference/pocket-tts-coreml",
                                  "42futures/plapre-pico-coreml")
    assert re.fullmatch(r"[a-f0-9]{40}", pack["revision"])
    assert pack["prefix"] in ("", "v4/english_18m_2026-10/", "phonon/phonon-31m-en/")
    if engine == "phonon":
        assert len(pack["voices"]) == 12 and all(name.startswith("en_us_") for name in pack["voices"])
        assert "constants_bin/default.safetensors" in {item["name"] for item in pack["files"]}
    names = {asset["name"] for asset in pack["files"]}
    assert len({name.casefold() for name in names}) == len(pack["files"])
    assert defaults[engine] in pack["voices"] and len(set(pack["voices"])) == len(pack["voices"])
    for asset in pack["files"]:
        name = asset["name"]
        assert not any(part in ("", ".", "..") for part in name.split("/"))
        assert not any(symbol in name for symbol in "\\?#%:")
        assert asset["size"] > 0 and re.fullmatch(r"[a-f0-9]{40}([a-f0-9]{24})?", asset["hash"])
    if engine == "plapre":
        assert {"speakers.json", "tokenizer.json", "rope_cos.npy", "rope_sin.npy"} <= names
        for model in ("Vocoder", "KanadeDecoder", "PlaprePico_int8"):
            assert model + ".mlpackage/Manifest.json" in names
            assert model + ".mlpackage/Data/com.apple.CoreML/weights/weight.bin" in names
    elif engine == "supertonic":
        assert {"tts.json", "unicode_indexer.json"} <= names
        for voice in pack["voices"]:
            assert "voice_styles/" + voice + ".json" in names
        for model in ["Vocoder", "DurationPredictor_v2", "TextEncoder_v2"] + [
            f"VectorEstimatorVariants/VectorEstimator_v2_L{n}_int6" for n in (128, 256, 512)
        ]:
            assert model + ".mlmodelc/coremldata.bin" in names
    else:
        assert {"arch.json", "pocket_state.json", "constants_bin/tokenizer.model",
                "constants_bin/text_embed_table.bin"} <= names
        for model in ("pocket_state", "mimi_decoder"):
            assert {model + ".mlmodelc/coremldata.bin", model + ".mlmodelc/model.mil"} <= names
        for voice in pack["voices"]:
            assert any(folder + voice + ".safetensors" in names for folder in ("voices/", "constants_bin/"))

cast = root / "Dependencies/CastBrowser"
assert '.copy("AdBlockingRules.json")' in (cast / "Package.swift").read_text(encoding="utf-8")
assert json.loads((cast / "Sources/CastBrowserFeature/AdBlockingRules.json").read_text(encoding="utf-8"))

with (root / "App/Info.plist").open("rb") as file:
    info = plistlib.load(file)
assert info["NSLocalNetworkUsageDescription"]
assert "CFBundleAlternateIcons" not in repr(info)
ats = info["NSAppTransportSecurity"]
assert ats["NSAllowsLocalNetworking"] is True
assert "NSAllowsArbitraryLoads" not in ats
assert set(ats["NSExceptionDomains"]) == {"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10"}
assert all(v == {"NSExceptionAllowsInsecureHTTPLoads": True} for v in ats["NSExceptionDomains"].values())
print(f"OK: {len(rows)} Xcode objects, test scheme, Muse, Village, VRM and Cast resources, embedded extensions and LAN Info.plist.")
