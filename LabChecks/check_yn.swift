// cat EngineLab/LabHumanStyle.swift EngineLab/LabHumanPose.swift EngineLab/YNMotion.swift LabChecks/check_yn.swift | swift -
enum LabLook { case iris, moss, ember, sea }

for variant in ["youngYN", "ynPortrait", "standard"] {
    for mood in LabHumanMood.allCases {
        for portrait in [false, true] {
            let pose = YNPose.forBot(mood, portrait: portrait, wake: false)
            let track = pose.bundledPose(standard: variant == "standard")
            if mood == .idle { precondition(track == (portrait ? .idle : .full)) }
            if mood == .working { precondition(track == .working) }
            if mood == .answering { precondition(track == (variant == "standard" ? .notes : .working)) }
            if [.waiting, .listening].contains(mood), variant != "standard" {
                precondition(track == .waiting && !track.repeats)
            }
            if mood == .finished { precondition(track == .milestone && !track.repeats) }
            if mood == .typing { precondition(track == .making) }
            for level in [0.0, 0.1, 0.7, 1.0] {
                for active in [false, true] {
                    let request = YNPlayback(pose: pose, variant: variant, portrait: portrait, moving: active,
                                             motion: level, metered: false, thumbnail: true, revision: 0)
                    precondition(request.mayAnimate == (level > 0 && active && mood != .paused))
                    precondition((8...14).contains(request.framesPerSecond))
                    precondition(request.bundleName == (variant == "ynPortrait" ? "youngYN" : variant))
                }
            }
        }
    }
}
precondition(YNPose.forBot(.idle, portrait: true, wake: true) == .waking)
precondition(!YNPose.waking.repeats)
precondition(YNPlayback.importedID("pack:../../foo") == nil)
precondition(YNPlayback.importedID(UUID().uuidString) == nil)
let testID = UUID()
precondition(YNPlayback.importedID("pack:" + testID.uuidString) == testID)
print("PASS 3 variants × 10 moods × 2 layouts × 4 motion levels × 2 activity states")
