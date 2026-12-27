"""Check local pinned Arkade API contracts without running or building the emulator."""
from pathlib import Path
import subprocess

root = Path(__file__).resolve().parents[1]
delta = root / "Dependencies" / "Delta"
core = delta / "Cores/DeltaCore/DeltaCore"


def verify():
    checked = 0
    for path, revision in (
        (delta, "8d768919b1fb6bf99ec2899b6e8e0146a8268637"),
        (core, "869042a5699b19df3cf9f3369a950737ff818149"),
        (delta / "Cores/MelonDSDeltaCore", "0a8a09a9416ba1c28abf00d4639f155915fb3c49"),
    ):
        actual = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=path, text=True).strip()
        if actual != revision:
            raise RuntimeError(f"{path}: unexpected revision {actual}")
        checked += 1
    for file, fragments in (
        (delta / "Cores/MelonDSDeltaCore/MelonDSDeltaCore/Bridge/MelonDSEmulatorBridge.mm",
         ("Config::ExternalBIOSEnable = false;", "Config::ExternalBIOSEnable = true;")),
        (core / "Emulator Core/EmulatorCore.swift",
         ("var rate = 1.0", "func activate(_ cheat: CheatProtocol) throws",
          "func deactivate(_ cheat: CheatProtocol)\n", "func saveSaveState(to url: URL)",
          "func load(_ saveState: SaveStateProtocol) throws")),
        (core / "Emulator Core/Video/VideoManager.swift", ("func snapshot() -> UIImage?",)),
        (core / "Model/Cheat.swift", ("public init(code: String, type: CheatType)",)),
        (core / "Protocols/Inputs/GameController.swift",
         ("func sustain(_ input: Input, value: Double = 1.0)", "func unsustain(_ input: Input)",
          "func mappedInput(for input: Input, receiver: GameControllerReceiver)")),
        (core / "UI/Game/GameViewController.swift", ("controllerView.addReceiver(emulatorCore)",)),
    ):
        source = file.read_text(encoding="utf-8")
        for fragment in fragments:
            if fragment not in source:
                raise RuntimeError(f"{file}: expected {fragment!r}")
            checked += 1
    print(f"{checked} pinned revision and source checks passed")


if __name__ == "__main__":
    verify()
