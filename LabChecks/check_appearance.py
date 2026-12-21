"""Exercise background storage and bot upgrades without building the app.

Run python LabChecks/check_appearance.py [--docker-image swift:6.2.1].
Uses the real Foundation code with minimal stand-ins for unrelated voice,
permission and handoff types. iOS file protection and Photos need a device.
"""
import argparse
from pathlib import Path
import json
import subprocess

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "EngineLab"


def probe():
    directory = (APP / "LabDirectory.swift").read_text(encoding="utf-8-sig")
    return "\n".join([
        (APP / "LabAppearance.swift").read_text(encoding="utf-8-sig"),
        """
enum PhoneAgentError: Error { case invalid(String), missing }
struct LabHandoff: Codable, Equatable {}
struct LabBotPermissions: Codable, Equatable {}
struct LabHumanStyle: Codable, Equatable {}
struct LabVoiceSettings: Codable, Equatable {
    struct Choice: Codable, Equatable {
        enum Kind: String, Codable { case system }
        var kind = Kind.system
        var id = ""
        var name = ""
    }
    var choice = Choice()
}
extension LabSkill { func relevance(_ goal: String) -> Int { 0 } }
""",
        directory.replace("import PhoneAgentCore", ""),
        r"""
func exercise() throws {
    let area = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: area, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: area) }
    let source = area.appendingPathComponent("original.jpg")
    let store = LabWallpaperFile(directory: area.appendingPathComponent("personal"))
    let first = Data([1, 2, 3])
    try first.write(to: source)
    precondition(!store.exists)
    try store.replace(with: Data(contentsOf: source))
    precondition(store.exists)
    for invalid in [Data(), Data(count: 8_000_001)] {
        do { try store.replace(with: invalid); fatalError("accepted invalid replacement") }
        catch is CocoaError {}
        let kept = try Data(contentsOf: store.file)
        precondition(kept == first)
    }
    try store.replace(with: Data([4, 5]))
    let next = try Data(contentsOf: store.file)
    precondition(next == Data([4, 5]))
    try store.remove()
    try store.remove()
    let original = try Data(contentsOf: source)
    precondition(!store.exists && original == first)
    for style in LabBackdrop.allCases {
        precondition(LabBackdrop.resolved(style.rawValue, hasPhoto: true) == style)
        precondition(LabBackdrop.resolved(style.rawValue, hasPhoto: false) == (style == .photo ? .tint : style))
    }
    precondition(LabBackdrop.resolved("invalid", hasPhoto: true) == .tint)
    precondition([-1, 360.1, Double.nan, 228].map(LabBackdrop.degrees) == [0, 360, 310, 228])
    for angle in 0...360 {
        let hue = Double(angle)
        if let position = LabBackdrop.warmPosition(hue) {
            precondition(LabBackdrop.studioRange.contains(position))
            precondition(Int(LabBackdrop.hue(at: position)) % 360 == angle % 360)
        } else {
            precondition(angle > 36 && angle < 290)
        }
    }
    precondition(LabDaylight.at(hour: 6, elevation: -1) == .dawn)
    precondition(LabDaylight.at(hour: 22, elevation: 3) == .dusk)
    precondition(LabDaylight.at(hour: 13, elevation: -11) == .night)
    precondition(LabDaylight.at(hour: 3, elevation: 12) == .day)
    precondition(LabDaylight.at(hour: 21, elevation: .nan) == .dusk)
    precondition(LabDaylight.at(hour: 0, elevation: nil) == .night)
    precondition(LabDaylight.greeting(hour: 21) == "God aften")
    var old = LabDirectory()
    precondition(old.current.mascotID == "youngYN")
    let originalID = old.active
    old.personalNotes = "keep"
    try old.profile(originalID, name: "Lumi", role: "Test", look: .iris)
    old.addThread()
    try old.editBot(originalID) { bot in
        bot.voice = "apple-voice"
        bot.appearance = LabHumanStyle()
    }
    try old.profile(nil, name: "Anna", role: "", look: .moss)
    let other = old.active
    try old.select(originalID)
    let legacy = try JSONEncoder().encode(old)
    precondition(!String(decoding: legacy, as: UTF8.self).contains("mascot"))
    var restored = try JSONDecoder().decode(LabDirectory.self, from: legacy)
    precondition(restored == old && restored.current.mascotID == "classic")
    try restored.editBot(originalID) {
        $0.mascot = "ynPortrait"
        $0.motion = 0.3
        $0.reactions = ["working": "typing"]
    }
    let updated = try JSONDecoder().decode(LabDirectory.self, from: JSONEncoder().encode(restored))
    precondition(updated == restored && updated.current.motionLevel == 0.3)
    precondition(updated.current.threads == old.current.threads && updated.current.voice == old.current.voice)
    precondition(updated.personalNotes == old.personalNotes && updated.current.name == "Lumi")
    let threadID = restored.current.selected
    let before = restored.current.threads
    try restored.project("  Rejse  ", thread: threadID, owner: originalID)
    precondition(restored.current.thread.projectName == "Rejse")
    let persisted = try JSONDecoder().decode(LabDirectory.self, from: JSONEncoder().encode(restored))
    precondition(persisted.current.thread.projectName == "Rejse")
    try restored.select(other)
    do {
        try restored.removeProject("Rejse", owner: originalID)
        fatalError("cross-owner project removal")
    } catch PhoneAgentError.missing {}
    try restored.project("Rejse", thread: restored.current.selected, owner: other)
    try restored.select(originalID)
    try restored.removeProject("Rejse", owner: originalID)
    precondition(restored.current.threads == before)
    try restored.select(other)
    precondition(restored.current.thread.projectName == "Rejse")
    print("PASS project persistence, bot isolation, non-destructive removal")
    precondition(restored.current.mascotID == "classic" && restored.current.motionLevel == 0.7)
    print("PASS background selection, replace/delete, daylight, older bot data, independent character and thread persistence")
}
try exercise()
"""])


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--docker-image")
    options = parser.parse_args()
    for asset in ["BlackGraphite", "BlackObsidian", "HomeShore", "PluginGmail"]:
        imageset = APP / "Assets.xcassets" / (asset + ".imageset")
        entries = json.loads((imageset / "Contents.json").read_text(encoding="utf-8-sig"))["images"]
        files = [imageset / row["filename"] for row in entries if row.get("filename")]
        assert files and all(f.is_file() and f.stat().st_size for f in files), asset
    command = ["swift", "-"]
    if options.docker_image:
        command = ["docker", "run", "--rm", "-i", "--network", "none", "--pull", "never",
                   options.docker_image] + command
    subprocess.run(command, input=probe().encode(), check=True)
