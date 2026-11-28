"""Install upstream Rhubarb locally for optional speech cues; no service restart."""
from pathlib import Path
import io, urllib.request, zipfile, hashlib, json
root=Path(__file__).resolve().parents[2]
url="https://github.com/DanielSWolf/rhubarb-lip-sync/releases/download/v1.14.0/Rhubarb-Lip-Sync-1.14.0-Windows.zip"
data=urllib.request.urlopen(url,timeout=60).read()
target=(root/"build/rhubarb").resolve()
target.mkdir(parents=True,exist_ok=True)
with zipfile.ZipFile(io.BytesIO(data)) as archive:
    for info in archive.infolist():
        path=(target/info.filename).resolve()
        if not path.is_relative_to(target): raise ValueError("Unsafe archive path")
        if info.is_dir(): path.mkdir(parents=True,exist_ok=True)
        else:
            path.parent.mkdir(parents=True,exist_ok=True)
            path.write_bytes(archive.read(info))
(target/"upstream.json").write_text(json.dumps({"url":url,"sha256":hashlib.sha256(data).hexdigest()},indent=2)+"\n")
print("Installed Rhubarb 1.14.0 in",target)
