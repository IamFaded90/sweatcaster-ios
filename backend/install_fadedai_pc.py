"""Prepare and apply the combined Windows backend update."""

from __future__ import annotations

import json
from pathlib import Path
from tempfile import NamedTemporaryFile, TemporaryDirectory


def atomic_write(path: Path, data: bytes) -> None:
    temporary = None
    try:
        with NamedTemporaryFile(dir=path.parent, prefix=path.name + ".", delete=False) as stream:
            temporary = Path(stream.name)
            stream.write(data)
        temporary.replace(path)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def read_source(path: Path, package: Path) -> bytes | None:
    if path.is_symlink() or path.resolve().parent != package:
        raise ValueError(f"Unexpected checkpoint source: {path.name}.")
    return path.read_bytes() if path.exists() else None


def install_launcher_status(package: Path) -> None:
    path = package / "fadedai.py"
    if not path.is_file():
        return
    code = path.read_text(encoding="utf-8")
    start = '    command = (\n        "$shortcut = Join-Path'
    end = "\n\ndef main() -> None:"
    health_helper = "def _open_qr_when_ready(io: BootIO) -> None:"
    if health_helper not in code or "    show_startup_status(io.root)" in code:
        return
    if code.count(start) != 1 or code.count(end) != 1:
        return
    code = code.replace(start, '    print("Klar til at forbinde · Åbn FadedAI på iPhone.", flush=True)\n' + start, 1)
    code = code.replace(end, "\n    from sweatcaster.pc_metrics import show_startup_status\n"
                        "    show_startup_status(io.root)\n" + end, 1)
    compile(code, str(path), "exec")
    path.write_bytes(code.encode("utf-8"))


def stage_image_launcher(root: Path):
    batch = read_source(root / "Start-FadedAI.bat", root)
    hook = b'"%~dp0scripts\\start_pc_images.py"'
    if batch is None or not any(hook in line and not line.lstrip().startswith((b"rem ", b"::"))
                               for line in batch.lower().splitlines()):
        return {}
    folder = root / "scripts"
    if folder.is_symlink() or folder.resolve(strict=True) != folder or not folder.is_dir():
        raise ValueError("Unexpected FadedAI launcher scripts folder.")
    path = folder / "start_pc_images.py"
    original = read_source(path, folder)
    updated = (Path(__file__).parent / path.name).read_bytes()
    compile(updated, str(path), "exec")
    plan = {path: (original, updated)} if updated != original else {}
    helper = folder / "start_animatediff.ps1"
    old = read_source(helper, folder)
    new = (Path(__file__).parent.parent / "tools" / helper.name).read_bytes()
    if old != new:
        plan[helper] = (old, new)
    return plan


def install_roest_location(package: Path, root: Path) -> None:
    """Point the installed backend at the tested local Røst runtime when available."""
    destination = package / "roest_location.py"
    # Keep a previously installed or user-configured location intact.
    if destination.exists() or destination.is_symlink():
        return
    try:
        root = root.resolve(strict=True)
        ready = json.loads((root / "roest-ready.json").read_text(encoding="utf-8"))
        required = [root / "roest-venv" / "Scripts" / "python.exe",
                    root / "roest-venv" / "Lib" / "site-packages" / "chatterbox" / "mtl_tts.py",
                    root / "roest-model" / "t3_mtl23ls_v2.safetensors",
                    root / "roest-model" / "s3gen.pt", root / "roest-model" / "ve.pt",
                    root / "roest-model" / "grapheme_mtl_merged_expanded_v1.json"]
        if not isinstance(ready, dict) or not {"mic", "nic"}.issubset(ready.get("tested", [])):
            return
        if not all(path.is_file() for path in required):
            return
        samples = root / "roest-model" / "audio_samples"
        if any(len(list(samples.glob(f"00_{speaker}_00_*.wav"))) != 1 for speaker in ("mic", "nic")):
            return
    except (OSError, RuntimeError, TypeError, ValueError):
        return
    destination.write_text("# Generated from the tested local Røst installation.\nROOT = " + repr(str(root)) + "\n",
                           encoding="utf-8")


def install(root: Path, *, apply: bool = True) -> list[Path]:
    from install_module_tabs import install as install_modules
    from install_pc_video_voice import install as install_voice
    from install_video_commentary import install as install_commentary
    from install_video_review import install as install_review

    root = root.resolve(strict=True)
    package = root / "sweatcaster"
    if package.is_symlink() or package.resolve(strict=True) != package or not (package / "api.py").is_file():
        raise ValueError("Choose the existing FadedAI PC checkpoint.")

    originals = {path.name: read_source(path, package) for path in package.glob("*.py")}
    with TemporaryDirectory(prefix="fadedai-pc-update-") as staging:
        staged_root = Path(staging)
        staged_package = staged_root / package.name
        staged_package.mkdir()
        for name, original in originals.items():
            if original is not None:
                (staged_package / name).write_bytes(original)

        install_commentary(staged_root, apply=True)
        install_modules(staged_root)
        install_voice(staged_root, apply=True)
        install_review(staged_root)
        install_launcher_status(staged_package)
        install_roest_location(staged_package, Path(__file__).resolve().parents[1] / "build")

        changes = {}
        for path in sorted(staged_package.glob("*.py")):
            updated = path.read_bytes()
            original = originals.get(path.name)
            if updated != original:
                changes[package / path.name] = original, updated
        changes.update(stage_image_launcher(root))

    if not apply:
        return list(changes)

    for path, (original, _) in changes.items():
        if read_source(path, path.parent) != original:
            raise ValueError(f"Checkpoint changed during update: {path.name}.")
        backup = path.with_name(path.name + ".before-fadedai-update")
        if original is not None and read_source(backup, path.parent) is None:
            atomic_write(backup, original)

    written = []
    try:
        for path, (original, updated) in changes.items():
            if read_source(path, path.parent) != original:
                raise ValueError(f"Checkpoint changed during update: {path.name}.")
            atomic_write(path, updated)
            written.append(path)
    except (OSError, ValueError):
        for path in reversed(written):
            original, _ = changes[path]
            if original is None:
                path.unlink()
            else:
                atomic_write(path, original)
        raise

    return list(changes)
