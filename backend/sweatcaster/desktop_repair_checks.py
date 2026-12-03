"""Verify proposed Python repairs with the same frozen tests before and after the edit."""

from pathlib import PurePosixPath

from sweatcaster.agent_repair_runner import IsolatedRunner, validate_files
from sweatcaster.desktop_runtime import DesktopError


def check_changes(root, base, revised, git, *, runner=None):
    results = []
    python = {path: text for path, text in revised.items() if path.endswith(".py")}
    if len(python) != len(revised):
        results.append("Swift-rettelsen afventer kompilering og afprøvning på Apples platform i GitHub.")
    if not python:
        return results
    before, after, tests = {}, {}, []
    for path, text in python.items():
        file = PurePosixPath(path)
        name = file.name
        # Preserve simple sibling imports for tools. Backend tests normally import the sweatcaster package.
        local = path.removeprefix("backend/") if path.startswith("backend/") else name
        before[local] = git(root, "show", f"{base}:{path}").decode("utf-8")
        after[local] = text
        test = "test_" + name
        location = "backend/" + test if path.startswith("backend/") else str(file.with_name(test))
        entry = git(root, "ls-tree", "-l", base, "--", location).decode().split()
        if len(entry) != 5 or entry[0] not in {"100644", "100755"} or entry[1] != "blob" or int(entry[3]) > 16000:
            continue
        test_code = git(root, "show", f"{base}:{location}").decode("utf-8")
        if "TestCase" in test_code and test not in before:
            before[test] = after[test] = test_code
            tests.append(test[:-3])
    try:
        validate_files(before, tests)
        validate_files(after, tests)
    except (ValueError, SyntaxError):
        results.append("Funktionskontrol afventer GitHub. Ingen matchende test passer til den lokale unittest-profil.")
        return results
    runner = runner or IsolatedRunner()
    if not runner.available()["ready"]:
        return results + ["Den isolerede Python-testmotor er utilgængelig. Funktionskontrol afventer GitHub."]
    first, last = runner.run(before, tests), runner.run(after, tests)
    if not last["passed"] or first["testDigest"] != last["testDigest"] or first["image"] != last["image"]:
        raise DesktopError("Rettelsen bestod ikke den samme isolerede funktionstest. Forslaget er stoppet før push.")
    if first["passed"]:
        results.append(f"{last['testsRun']} isolerede test bestod både før og efter rettelsen. Buildfejlen skal stadig afprøves i GitHub.")
    else:
        results.append(f"Før rettelsen fejlede testen. Efter rettelsen bestod alle {last['testsRun']} test i den samme lokale containerprofil.")
    return results
