"""Static inventory, not screenshots or evidence of iOS execution.
Run python -B tools/check_muse_views.py [--csv PATH] from the repository root.
"""
from pathlib import Path
import re
import csv
import argparse
import struct
from collections import Counter

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "App"
TARGETS = ("App", "ShareExtension", "BroadcastExtension", "Shared", "Widgets", "Dependencies")
VIEW = re.compile(r"(?:var|func)\s+\w+[^\n{]*some View\b|struct \w+\s*:\s*View\b")
# Exclude labels of supplied content, interpolations, code, and translated keys.
PROSE = re.compile(r'\b(?:Text|FadedDetailText)\("([^"\\\n]{81,})"\)')
VISUAL = re.compile(r'\b(?:Muse(?:Place|Tool|ControlLabel|Choice|Panel|Route|Scene|Thumbnail|IllustratedHeader|Pose)|\w*Tile|\w*Artwork|\w*PictureButton|\w*Hero|\w*Cover|FadedNavigationRow|FadedEmptyState)\b|Image\(uiImage')
ACTIONS = re.compile(r'\b(?:Button|NavigationLink|PhotosPicker|MusePanel|MuseRoute|MusicPictureButton|Picker|Toggle|DisclosureGroup)[ (<{]')
ANIMATED = re.compile(r'MusePress\(|\.animation\(|withAnimation\(|\.symbolEffect\(|matchedGeometryEffect\(')


def read(file):
    return file.read_text(encoding="utf-8-sig")


def inventory():
    for name in TARGETS:
        files, views, visual, prose = 0, 0, 0, 0
        for file in sorted((ROOT / name).rglob("*.swift")):
            if not file.is_file() or file.is_symlink() or any(
                p in file.parts for p in (".build", "Pods", "Tests", "Examples", "TestsSupport")
            ):
                continue
            files += 1
            text = read(file)
            if not VIEW.search(text):
                continue
            views += 1
            labels = list(PROSE.finditer(text))
            pictures = len(VISUAL.findall(text))
            visual += bool(pictures)
            prose += len(labels)
            yield [file.relative_to(ROOT).as_posix(), len(ACTIONS.findall(text)), pictures,
                   len(ANIMATED.findall(text)), len(labels),
                   " ".join(str(text.count("\n", 0, m.start()) + 1) for m in labels)]
        print(name, "files", files, "view files", views, "picture hooks", visual, "long literals", prose)


def check():
    code = {file.stem: read(file) for file in APP.glob("*.swift")}
    source = "\n".join(code.values())
    for name in ("muse-tools", "muse-dark", "muse-options", "muse-scenes"):
        data = (APP / "Mascots" / (name + ".png")).read_bytes()
        assert data[:8] == b"\x89PNG\r\n\x1a\n", name
        if name == "muse-options":
            assert struct.unpack(">II", data[16:24]) == (1536, 1024)
    rects = re.findall(r'CGRect\(x: (\d+), y: (\d+), width: (\d+), height: (\d+)\)', code["SettingsOverview"])
    assert len(rects) == 9
    for rect in rects:
        x, y, w, h = map(int, rect)
        assert w > 0 and h > 0 and x + w <= 479 and y + h <= 871, rect
    groups = {
        "SettingsOverview": ["$presentedShortcut", "VoiceCloneCreationView(language: sampleLanguage",
                             "selected = identifier", "voiceBot = \"\"", "StatusFigureStrip", "SettingsPicture.voice.image"],
        "SongStudioView": ["ownedLinkInputs", "SongOwnedAudio.directFile(audioLink)", "guard ownsMusic",
                           "Skriv selv eller få et tekstforslag", "SongTextAssistant.lyrics", "Min stemme",
                           "showSingingVoice = true", "draft.lyrics = lyricPreview"],
        "OfflineStudioGallery": ["confirmAutoClear", "confirmKeepPrivate", "studioPanelTile(.voice",
                                 "studioPanelTile(.pictures", "studioPanelTile(.storage", "studioPanelTile(.conversation"],
        "OfflineStudioImages": ["StudioImageModel.allCases", "MuseTool.watercolor", "privatePCModelPicker"],
        "ClonedVoiceView": ["voice.create.record", "voice.create.import", "voice.create.submit", "Slet prøven"],
        "Components": ["let open = external ?? $expanded", "reduced || calm", "MuseControlLabel",
                       "NavigationLink { destination() }"],
    }
    for file, items in groups.items():
        missing = [item for item in items if item not in code[file]]
        assert not missing, (file, missing)
    symbols = Counter(re.findall(r'\bMuse(?:Panel|Choice|ControlLabel|Route)\([^\n]*?icon: "([^"]+)"', source))
    resolver = code["Components"].split("static func illustration(for icon:")[1].split("struct MuseThumbnail")[0]
    missing = [key for key in symbols if f'"{key}"' not in resolver]
    assert not missing, f"No artwork for {missing}"
    print("OK: illustration sheets, 9 regions,", sum(map(len, groups.values())), "source checks,",
          len(symbols), "explicit artwork keys")
    print("MusePanel / MuseRoute call sites:", source.count("MusePanel("), source.count("MuseRoute("))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--csv", type=Path)
    args = parser.parse_args()
    rows = sorted(inventory(), key=lambda row: (-row[4], -row[1], row[0]))
    if args.csv:
        with args.csv.open("w", encoding="utf-8-sig", newline="") as out:
            writer = csv.writer(out, delimiter=";")
            writer.writerow(["Fil", "Kontroller", "Billedmarkører", "Bevægelsesmarkører",
                             "Lange tekststykker", "Linjer"])
            writer.writerows(rows)
    check()
