"""Windows entry point for FadedAI. Errors stay visible without a console."""

import ctypes
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from tempfile import NamedTemporaryFile


def launch_release():
    home = Path(__file__).resolve().parent
    pointer = home / "current-release.json"
    if not pointer.is_file():
        return False
    row = json.loads(pointer.read_text(encoding="utf-8-sig"))

    def entry(key):
        release = row.get(key)
        if isinstance(release, str) and re.fullmatch(r"[A-F0-9]{20}", release):
            path = home / "releases" / release / Path(__file__).name
            if path.is_file() and path.resolve() == path:
                return path
        return None

    current = entry("current")
    previous = entry("previous")
    if current is None and previous is not None and os.name == "nt" and "--headless" not in sys.argv:
        restore = ctypes.windll.user32.MessageBoxW(None, "Windows-appen mangler filer. Åbn den tidligere version?",
                                                 "FadedAI til Windows", 0x24)
        if restore == 6:
            with NamedTemporaryFile(dir=home, delete=False) as stream:
                temp = Path(stream.name)
                stream.write(json.dumps(dict(row, current=row["previous"], previous=None)).encode())
            try:
                temp.replace(pointer)
            finally:
                temp.unlink(missing_ok=True)
            current = previous
    if current is None:
        raise FileNotFoundError("Windows-versionens startfil mangler.")
    subprocess.Popen([sys.executable, "-B", str(current), *sys.argv[1:]], cwd=home,
                     creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
    return True


if __name__ == "__main__":
    try:
        if launch_release():
            raise SystemExit(0)
        # A separate Python installation keeps recovery available if the backend venv fails.
        from sweatcaster.desktop_runtime import checkpoint

        root = checkpoint()
        if root:
            packages = root / ".venv" / "Lib" / "site-packages"
            if packages.is_dir():
                sys.path.append(str(packages))
        from sweatcaster.desktop_app import main

        main()
    except (Exception, SystemExit) as exc:
        if isinstance(exc, SystemExit) and exc.code in (0, None):
            raise
        if os.name == "nt" and "--headless" not in sys.argv:
            ctypes.windll.user32.MessageBoxW(
                None,
                "FadedAI-vinduet kunne ikke åbnes. Prøv genvejen igen. "
                "Du kan også bruge den eksisterende FadedAI-genvej til at starte PC-tjenesten.",
                "FadedAI til Windows", 0x10,
            )
        else:
            print("FadedAI kunne ikke starte:", exc, file=sys.stderr)
        raise SystemExit(1) from None
