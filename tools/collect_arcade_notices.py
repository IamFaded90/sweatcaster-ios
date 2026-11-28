"""Bundle original license notices from the exact dependency checkouts."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

def main():
    delta = ROOT / "Dependencies/Delta"
    files = [delta / "COPYING", ROOT / "Dependencies/VideoEditorKit/LICENSE"]
    for file in (delta / "Cores").rglob("*"):
        if file.is_file() and file.name.lower() in {"license", "license.txt", "copying", "copying.txt", "copying.md", "license.md", "authors", "authors.txt"}:
            files.append(file)
    parts = ["FadedAI · Arkade og Klip · Open source\n\nDelta: Riley Testut and contributors\nhttps://github.com/rileytestut/Delta\nPinned source: 8d768919b1fb6bf99ec2899b6e8e0146a8268637\n\nVideoEditorKit: didisouzacosta and contributors\nhttps://github.com/didisouzacosta/VideoEditorKit\nPinned source: c917b1e99ddc631b754a43704c05dfe3836e8183\n\nSource retrieval: tools/prepare_arcade.py in the FadedAI source tree.\nOriginal component licenses follow, without modification.\n"]
    for file in sorted(set(files)):
        parts += ["\n\n" + "=" * 64 + "\n" + file.relative_to(ROOT).as_posix() + "\n\n", file.read_text(encoding="utf-8", errors="replace")]
    target = ROOT / "App/Assets/ArcadeNotices.txt"
    target.write_text("".join(parts), encoding="utf-8")
    print("Collected", len(files), "license and author notices")

if __name__ == "__main__": main()
