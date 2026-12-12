"""Verify the Windows extension + existing base modules without starting either application.

Run with Python -I -B. Only the four required source files are read from the
installation. No configuration, model, credential or pairing files are copied.
"""
import argparse
import os
from pathlib import Path
import sys
import socket
import tempfile


def offline(event, args):
    # Windows asyncio implements its wakeup pipe via a private socketpair.
    # No listener or client outside that standard-library call is permitted.
    if (event in {"socket.connect", "socket.bind"} and sys.platform == "win32"
            and args[1][0] in {"127.0.0.1", "::1"} and sys._getframe(1).f_code is socket.socketpair.__code__):
        return
    if event in {"socket.connect", "socket.bind", "socket.getaddrinfo", "subprocess.Popen", "os.startfile",
                 "os.system", "os.spawn", "os.exec"}:
        raise PermissionError(f"Forbidden during local overlay test: {event}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", type=Path, required=True, help="Local base folder containing sweatcaster/dto.py")
    args = parser.parse_args()
    base = args.base.resolve(strict=True) / "sweatcaster"
    backend = Path(__file__).resolve().parent
    if base.is_symlink() or base.resolve(strict=True) != base:
        parser.error("Use a local source directory without redirected paths.")
    sys.dont_write_bytecode = True
    os.environ["PYTEST_DISABLE_PLUGIN_AUTOLOAD"] = "1"
    with tempfile.TemporaryDirectory(prefix="arian-overlay-", dir=backend) as temp:
        target = Path(temp)
        package = target / "sweatcaster"
        package.mkdir()
        for name in ("__init__.py", "dto.py", "models.py", "util.py"):
            code = base / name
            if code.resolve(strict=True) != code or not code.is_file():
                parser.error("Missing or redirected base module " + name)
            (package / name).write_bytes(code.read_bytes())
        for code in (backend / "sweatcaster").glob("*.py"):
            if code.is_file() and code.resolve() == code:
                (package / code.name).write_bytes(code.read_bytes())
        tests = ["test_desktop_cases.py", "test_desktop_agent.py", "test_desktop_skills.py",
                 "test_desktop_repair.py", "test_desktop_models.py"]
        for name in tests:
            (target / name).write_bytes((backend / name).read_bytes())
        # No user preferences are needed. All fixtures and databases stay in this copy.
        for key in list(os.environ):
            if key.startswith(("FADEDAI_", "SWEATCASTER_")):
                os.environ.pop(key)
        for key in ("LOCALAPPDATA", "APPDATA", "USERPROFILE", "HOME"):
            os.environ[key] = str(target)
        sys.path.insert(0, str(target))
        import pytest
        sys.addaudithook(offline)
        from sweatcaster import arian_case_routes, desktop_app, dto, pc_image_engine, pc_metrics
        for module in (desktop_app, dto, arian_case_routes, pc_metrics, pc_image_engine):
            assert Path(module.__file__).resolve().parent == package
        assert arian_case_routes.ApiError is dto.ApiError is pc_metrics.ApiError is pc_image_engine.ApiError
        print("Isolated local source overlay confirmed. Network, child processes and server binds blocked.")
        return pytest.main(["-q", "-p", "no:cacheprovider", "--tb=short", "--basetemp", str(target / "fixtures"),
                            "-k", "not test_ollama_http_reads_progress_and_proves_actual_chat",
                            *(str(target / name) for name in tests)])


if __name__ == "__main__":
    raise SystemExit(main())
