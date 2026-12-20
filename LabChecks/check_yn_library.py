"""Run YNLibrary's import/lookup/removal code with temporary fixture files.

Only the ImageIO decode, iOS sandbox scope and file attributes are replaced.
The separate check_yn_assets.py validates the actual bundled images.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def probe():
    def source(name):
        return (ROOT / "EngineLab" / (name + ".swift")).read_text(encoding="utf-8-sig")

    original = source("YNLibrary")
    body = original[original.index("struct YNPack:"):original.index("        guard let source = CGImageSource")]
    body = body.replace("URL.applicationSupportDirectory", "area")
    body = body.replace("let scoped = url.startAccessingSecurityScopedResource()", "")
    body = body.replace("defer { if scoped { url.stopAccessingSecurityScopedResource() } }", "")
    body = body.replace("[.atomic, .completeFileProtection]", "[.atomic]")
    body = body[:body.index("        var storage = root")] + body[body.index("        try Task.checkCancellation()", body.index("var storage = root")):]
    body += "\n        return bytes\n    }\n"
    body += original[original.index("    struct Track:"):original.index("    private static func thumbnail")] + "}\n"
    return "\n".join([
        "import Foundation",
        "let area = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)",
        "enum LabLook { case iris, moss, ember, sea }",
        source("LabHumanStyle"), source("LabHumanPose"), source("YNMotion"), body,
        r"""
func exerciseLibrary() async throws {
    let files = FileManager.default
    let src = area.appendingPathComponent("source")
    try files.createDirectory(at: src, withIntermediateDirectories: true)
    defer { try? files.removeItem(at: area) }
    let library = YNLibrary.shared
    let fixture = Data("local test".utf8)
    let idle = src.appendingPathComponent("idle.png")
    let sheet = src.appendingPathComponent("waiting-0.webp")
    try fixture.write(to: sheet)
    do { _ = try await library.add(src); fatalError("missing idle accepted") }
    catch YNLibrary.ImportError.missing {}
    try fixture.write(to: idle)
    do { _ = try await library.add(src); fatalError("partial sheet set accepted") }
    catch YNLibrary.ImportError.incomplete {}
    let none = try await library.list()
    precondition(none.isEmpty)
    for n in 1...7 { try fixture.write(to: src.appendingPathComponent("waiting-\(n).webp")) }
    try fixture.write(to: src.appendingPathComponent("waiting.png"))
    try fixture.write(to: src.appendingPathComponent("unrelated.txt"))
    let one = try await library.add(src)
    let same = try await library.add(src)
    precondition(same.id == one.id)
    let two = try await library.add(idle)
    precondition(one.id != two.id && one.poses["waiting"] == 8 && two.poses == ["idle": 0])
    let request = YNPlayback(pose: .waiting, variant: one.variant, portrait: true, moving: true, motion: 1,
                             metered: false, thumbnail: false, revision: 1)
    let live = await library.track(request)
    precondition(live.imported && live.sheets == 8 && live.pose == .waiting)
    let entries = try files.contentsOfDirectory(atPath: live.folder.path)
    precondition(entries.count == 11 && !entries.contains("unrelated.txt"))
    let bytes = try Data(contentsOf: live.file(0))
    precondition(bytes == fixture)
    try await library.delete(one.id)
    try await library.delete(one.id)
    let fallback = await library.track(request)
    let remaining = try await library.list()
    precondition(!fallback.imported && !files.fileExists(atPath: live.folder.path))
    precondition(remaining.map(\.id) == [two.id])
    let original = try Data(contentsOf: idle)
    precondition(original == fixture)
    let three = try await library.add(src)
    precondition(three.id != one.id && three.poses == one.poses)
    let duplicate = src.appendingPathComponent("idle.jpg")
    try fixture.write(to: duplicate)
    do { _ = try await library.add(src); fatalError("duplicate accepted") }
    catch YNLibrary.ImportError.invalid {}
    let tooBig = area.appendingPathComponent("oversize.jpg")
    try Data(count: 8_000_001).write(to: tooBig)
    do { _ = try await library.add(tooBig); fatalError("oversized file accepted") }
    catch YNLibrary.ImportError.limit {}
    let attempt = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await library.add(idle)
    }
    do { _ = try await attempt.value; fatalError("cancelled import accepted") }
    catch is CancellationError {}
    let final = try await library.list()
    precondition(final.count == 2)
    print("PASS YN file lifecycle · partial pack, static portrait, atlas, deletion, fallback, reimport, duplicate, limit and cancellation")
}
try await exerciseLibrary()
"""])


if __name__ == "__main__":
    import subprocess
    subprocess.run(["swift", "-swift-version", "5", "-"], input=probe().encode(), check=True)
