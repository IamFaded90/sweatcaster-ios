"""Refresh descriptive text only from Kilde/Kode/01/ekstra/plugin-catalog. No network."""
import argparse
import hashlib
import json
from pathlib import Path
import re

HERE = Path(__file__).resolve().parent
SWIFT = HERE.parent / "App" / "FadedServiceCatalog.swift"
DA = HERE / "faded_service_catalog.da.txt"
START = '    private static let directory = #"""\n'
END = '\n    """#'
CATEGORIES = {"automation", "coding", "data-analytics", "design", "documents", "other", "productivity", "research"}
# These details did not match their SHA-256 in the original v1 index. Require review
# before reintroducing them even if a future manifest supplies a different hash.
QUARANTINED = {"obsidian", "honcho", "hindsight", "mem0", "paper", "sunra", "apple-apps", "gitlab", "trypost"}
PAUSED = {"instagram", "meta-ads"}


def descriptions():
    result = {}
    for line in DA.read_text(encoding="utf-8").splitlines():
        slug, summary = line.split(" ", 1)
        if slug in result or not summary or "|" in summary:
            raise ValueError(f"Bad translation {slug}")
        result[slug] = summary
    return result


def entries(root, translations):
    index = json.loads((root / "catalog.json").read_bytes())
    if index["schemaVersion"] != 1 or index["catalogVersion"] != "v1":
        raise ValueError("Check catalogue format")
    seen = set()
    for entry in index["plugins"]:
        slug, version = entry["slug"], entry["version"]
        if slug in seen or not re.fullmatch(r"[a-z0-9-]{1,60}", slug) or not re.fullmatch(r"1\.\d+\.\d+", version):
            raise ValueError(f"Review entry {slug} {version}")
        seen.add(slug)
        if slug in QUARANTINED | PAUSED or slug not in translations:
            continue
        file = (root / slug / (version + ".json")).resolve()
        if not file.is_relative_to(root.resolve()):
            raise ValueError(slug)
        data = file.read_bytes()
        if hashlib.sha256(data).hexdigest() != entry["detailSha256"]:
            raise ValueError(f"Checksum mismatch {slug}")
        item = json.loads(data)
        name, category = item["name"], item["category"]
        if item["slug"] != slug or item["version"] != version or category not in CATEGORIES:
            raise ValueError(slug)
        if not re.fullmatch(r"[\w .&+()'-]{1,60}", name) or len(item["apps"]) != 1:
            raise ValueError(f"Review {slug}")
        server = item["apps"][0]["server"]
        transport = server["transport"]
        auth = "+".join(a["kind"] for a in server.get("auth", [])) or "unknown"
        if transport not in {"http", "stdio"} or auth not in {"link", "key", "link+key", "local", "unknown"}:
            raise ValueError(f"Review connection for {slug}")
        # Drop all prompts, URLs, credentials, executable metadata and tool definitions.
        yield "|".join([slug, name, category, transport, auth, translations[slug]])
    if translations.keys() - seen:
        raise ValueError(f"Missing entries {sorted(translations.keys() - seen)}")


def render(source, rows):
    before, tail = source.split(START)
    _, after = tail.split(END, 1)
    return before + START + "\n".join("    " + row for row in sorted(rows)) + END + after


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    records = list(entries(args.source, descriptions()))
    current = SWIFT.read_text(encoding="utf-8")
    new = render(current, records)
    if args.check:
        if current != new:
            raise SystemExit("Service catalogue needs updating")
    elif current != new:
        SWIFT.write_text(new, encoding="utf-8", newline="\n")
    print(f"{len(records)} descriptions verified")
