"""Download an immutable GGUF and verify it before registration in Ollama.

No service restart, model-default change, or application deployment is performed.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path

import requests


def verify(path, spec):
    if not path.is_file() or path.stat().st_size != spec["bytes"]:
        return False
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(8 * 1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest() == spec["sha256"]


def download(spec, directory):
    directory.mkdir(parents=True, exist_ok=True)
    target = directory / spec["filename"]
    if verify(target, spec):
        print("Verified existing GGUF", flush=True)
        return target
    if target.exists():
        raise RuntimeError("Existing final file failed verification; preserve it for inspection.")
    partial = target.with_suffix(".gguf.part")
    offset = partial.stat().st_size if partial.exists() else 0
    if offset > spec["bytes"]:
        raise RuntimeError("Partial file is larger than the pinned release.")
    if offset < spec["bytes"]:
        url = "https://huggingface.co/{repository}/resolve/{revision}/{filename}".format(**spec)
        with requests.get(url, headers={"Range": f"bytes={offset}-"} if offset else {},
                          stream=True, timeout=(20, 90)) as response:
            response.raise_for_status()
            if offset and (response.status_code != 206 or
                           not response.headers.get("Content-Range", "").startswith(f"bytes {offset}-")):
                raise RuntimeError("Server did not honor the resume position.")
            report = offset // (256 * 1024 * 1024)
            with partial.open("ab" if offset else "wb") as stream:
                for chunk in response.iter_content(4 * 1024 * 1024):
                    if not chunk:
                        continue
                    offset += len(chunk)
                    if offset > spec["bytes"]:
                        raise RuntimeError("Download exceeded the pinned size.")
                    stream.write(chunk)
                    current = offset // (256 * 1024 * 1024)
                    if current != report:
                        report = current
                        print(f"Downloaded {offset / spec['bytes']:.0%}", flush=True)
                stream.flush()
                os.fsync(stream.fileno())
    if not verify(partial, spec):
        raise RuntimeError("GGUF failed the pinned size/SHA-256 verification.")
    partial.replace(target)
    print("Verified SHA-256", flush=True)
    return target


def register(path, spec):
    # Ollama's local create endpoint imports the verified file, including its
    # embedded tokenizer/template. Its active model cache remains unchanged.
    import subprocess
    modelfile = path.parent / "FadedAI.Modelfile"
    modelfile.write_text('FROM "' + str(path).replace("\\", "/") + '"\n'
                        'PARAMETER num_ctx 2048\nPARAMETER num_predict 384\n', encoding="utf-8")
    with (path.parent / "ollama-create.log").open("w", encoding="utf-8") as log:
        subprocess.run(["ollama", "create", spec["tag"], "-f", str(modelfile)], check=True,
                       stdout=log, stderr=log)
    print("Registered " + spec["tag"], flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("spec", type=Path)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--register", action="store_true")
    args = parser.parse_args()
    spec = json.loads(args.spec.read_text(encoding="utf-8"))
    file = download(spec, args.directory)
    if args.register:
        register(file, spec)
