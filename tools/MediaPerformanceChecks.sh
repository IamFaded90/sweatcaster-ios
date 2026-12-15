#!/bin/sh
# Run in a local Swift Linux container with the repo mounted read-only at /src.
# Only the Swift policies and an instrumented observer body are exercised.
set -eu
cd /src
swiftc -frontend -parse -swift-version 5 App/AgentImageWorkbench.swift App/StudioImageControls.swift App/MusicPlayer.swift App/PhoneVideoStudio.swift App/VillageMapView.swift App/VillageSceneAtmosphere.swift
{
    echo 'import Foundation'
    sed -n '/^enum VillageRenderBudget {/,/^}/p' App/VillageSceneAtmosphere.swift
    sed -n '/^    enum Size: Int, CaseIterable, Sendable {/,/^    }/p' App/StudioImageControls.swift
    cat <<'SWIFT'
let file = URL(fileURLWithPath: "/tmp/nonexistent.png")
precondition(Set(Size.allCases.map { $0.key(file) }).count == 2)
precondition(Size.thumbnail.rawValue == 384 && Size.workbench.rawValue == 1280)
for low in [true, false] {
    for hot in [true, false] {
        for critical in [true, false] {
            let budget = VillageRenderBudget.select(lowPower: low, serious: hot, critical: critical)
            precondition(budget.mapFPS == (critical ? 8 : hot ? 12 : low ? 15 : 30))
            precondition(budget.effectsFPS == (critical ? 0 : hot ? 6 : low ? 10 : 20))
        }
    }
}
struct Sample {
    let seconds: Double
    var duration: Sample { self }
}
final class Clock {
    var rate = 1.0, now = 0.0
    func currentTime() -> Sample { Sample(seconds: now) }
}
final class Observer {
    var writes = 0
    var position = 0.0 { didSet { writes += 1 } }
    var duration = 180.0 { didSet { writes += 1 } }
    var playing = true { didSet { writes += 1 } }
    var restoreAt: Double?
    var current: (duration: Double, id: Int)? = (180.0, 0)
    let player = Clock()
    func finishTransition() {}
    func tick(_ item: Sample) {
SWIFT
    sed -n '/let wasPlaying = self.playing/,/if previousDuration != seconds/p' App/MusicPlayer.swift
    cat <<'SWIFT'
    }
}
let observer = Observer()
for i in 1...120 {
    observer.player.now = Double(i) / 2
    observer.tick(Sample(seconds: 180))
}
precondition(observer.writes == 120 && observer.position == 60)
observer.player.rate = 0
observer.tick(Sample(seconds: 190))
precondition(!observer.playing && observer.duration == 190 && observer.writes == 122)
observer.restoreAt = 42
observer.player.now = 12
observer.tick(Sample(seconds: .nan))
precondition(observer.position == 60 && observer.duration == 180)
print("PASS: preview size keys, 8 thermal/power states, 120 ticks with 120 writes, pause, duration change, seek protection")
SWIFT
} | tr -d '\r' | swift -swift-version 5 -
