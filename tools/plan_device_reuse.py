"""Reuse build 161's verified device candidate only for this CI-only repair.

Any other source change, expired artifact, or unavailable evidence chooses a full
device build. Fresh simulator tests remain mandatory before publication.
"""
import json
import os
from pathlib import Path
import re
import subprocess
from urllib.request import Request, urlopen

REPO = "IamFaded90/sweatcaster-ios"
RUN = 50063979784
SOURCE = "abd7bb1a1c3344bf42e84ed942b3a5a5fb48e1f0"
ARTIFACT = 17128606208
DIGEST = "sha256:515eb7993e30be0dad09d8b2b96f8b8191172c739cb0b97ff2ab2b211b8df2ec"
BRANCH = "codex/ipa-fadedai-155"
CI_ONLY = {".github/workflows/build.yml", "tools/plan_device_reuse.py",
           "tools/test_plan_device_reuse.py", "tools/check_fastwan_install.py",
           "tools/test_check_fastwan_install.py", "tools/test_prepare_arcade.py",
           "tools/prepare_arcade.py"}


def ensure_source():
    # checkout's shallow history may no longer include build 161 after another fix.
    # Fetch only the pinned commit, not all historical assets or a moving branch.
    result = subprocess.run(["git", "cat-file", "-e", SOURCE + "^{commit}"],
                            capture_output=True, timeout=20)
    if result.returncode:
        subprocess.run(["git", "fetch", "--no-tags", "--depth=1", "origin", SOURCE],
                       check=True, capture_output=True, timeout=60)


def device_recipe(workflow):
    section = workflow.split("\n  build:\n", 1)[1]
    section = re.split(r"\n  [\w-]+:\n", section, maxsplit=1)[0]
    # Even small flag, action, SDK or signing changes require fresh binaries.
    return section.strip()


def arcade_recipe(text):
    # Only network handling in git() may differ. The Delta revision, cores,
    # checkout arguments and all source patches must match the device build.
    before, body = text.split("\ndef git(", 1)
    return before, body.split("\ndef main():", 1)[1]


def same_arcade_inputs():
    path = "tools/prepare_arcade.py"
    previous = subprocess.check_output(["git", "show", SOURCE + ":" + path], text=True, timeout=20)
    return arcade_recipe(previous) == arcade_recipe(Path(path).read_text(encoding="utf-8"))


def eligible(changed, run, jobs, artifacts):
    if set(changed) - CI_ONLY:
        return False
    if (run.get("id") != RUN or run.get("head_sha") != SOURCE or run.get("event") != "push"
            or run.get("head_branch") != BRANCH or run.get("conclusion") != "failure"
            or run.get("status") != "completed" or run.get("path") != ".github/workflows/build.yml"):
        return False
    if not any(j.get("name") == "build" and j.get("id") == 154341809409
               and j.get("conclusion") == "success" for j in jobs):
        return False
    return any(a.get("id") == ARTIFACT and a.get("name") == "FadedAI-device-candidate"
               and a.get("expired") is False and a.get("digest") == DIGEST
               and a.get("workflow_run", {}).get("head_sha") == SOURCE for a in artifacts)


def api(path):
    req = Request(f"https://api.github.com/repos/{REPO}/{path}", headers={
        "Accept": "application/vnd.github+json", "User-Agent": "FadedAI-device-reuse"})
    req.add_unredirected_header("Authorization", "Bearer " + os.environ["GH_TOKEN"])
    with urlopen(req, timeout=20) as response:
        data = response.read(2_000_001)
    if len(data) > 2_000_000:
        raise ValueError("GitHub evidence exceeded its limit")
    return json.loads(data)


def main():
    reuse = False
    try:
        ensure_source()
        changed = subprocess.check_output(
            ["git", "diff", "--no-renames", "--name-only", SOURCE, "HEAD", "--"], text=True, timeout=20).splitlines()
        original = subprocess.check_output(
            ["git", "show", SOURCE + ":.github/workflows/build.yml"], text=True, timeout=20)
        current = Path(".github/workflows/build.yml").read_text(encoding="utf-8")
        if (os.environ.get("GITHUB_REF_NAME") == BRANCH and os.environ.get("GITHUB_EVENT_NAME") == "push"
                and not (set(changed) - CI_ONLY) and device_recipe(original) == device_recipe(current)
                and same_arcade_inputs()):
            run = api(f"actions/runs/{RUN}")
            jobs = api(f"actions/runs/{RUN}/jobs?per_page=100")["jobs"]
            artifacts = api(f"actions/runs/{RUN}/artifacts?per_page=100")["artifacts"]
            reuse = eligible(changed, run, jobs, artifacts)
    except (OSError, ValueError, KeyError, IndexError, TypeError, subprocess.SubprocessError):
        print("Previous device candidate could not be verified; selecting a full build.")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
        output.write(f"reuse={'true' if reuse else 'false'}\n")
    print("Reusing unchanged device binaries from build 161; fresh tests are still required."
          if reuse else "Compiling the current device sources.")


if __name__ == "__main__":
    main()
