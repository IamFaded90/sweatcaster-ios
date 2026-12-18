// Compile in isolation alongside LabHumanStyle.swift and LabHumanPose.swift.
// swiftc -parse-as-library EngineLab/LabHuman{Style,Pose}.swift LabChecks/LabHumanChecks.swift
import Foundation

#if !LAB_DEVICE_CHECKS
// Standalone compilation only. check_device_logic.py supplies the app's LabLook.
enum LabLook: CaseIterable { case iris, moss, ember, sea }
#endif

@main struct LabHumanChecks {
    static func main() throws {
        for look in LabLook.allCases {
            let original = LabHumanStyle.preset(look)
            var style = original
            style.beard.toggle()
            style.glasses.toggle()
            style.freckles.toggle()
            style.hair = .shaved
            style.energy = .spirited
            let data = try JSONEncoder().encode(style)
            let saved = try JSONDecoder().decode(LabHumanStyle.self, from: data)
            precondition(saved == style && saved != original)
        }
        func pose(_ mood: LabHumanMood, _ t:Double, _ moving: Bool = true, _ mouth: Double? = nil) -> LabHumanPose {
            LabHumanPose.sample(mood,time:t,elapsed:t,energy:.natural,mouthOpen:mouth,moving:moving)
        }
        for mood in LabHumanMood.allCases {
            precondition(pose(mood,0,false,0) == pose(mood,20,false,1))
            for tick in 0...2000 {
                let p = pose(mood,Double(tick)/100)
                precondition((0...1).contains(p.blink) && (0...1).contains(p.jaw))
                precondition(abs(p.gazeX) <= 1 && abs(p.gazeY) <= 1)
            }
        }
        precondition(pose(.idle,2.4).blink == 0 && pose(.idle,2.48).blink == 1)
        precondition(pose(.idle,2.65).blink == 0)
        precondition(pose(.typing,1).gazeY > 0 && pose(.working,1).gazeY < 0)
        precondition(pose(.failed,0).smile < 0 && pose(.finished,0).smile > 0.8)
        precondition(pose(.paused,1) == pose(.paused,200))
        precondition(pose(.speaking,1,true,-1).jaw == 0 && pose(.speaking,1,true,2).jaw == 1)
        precondition(pose(.speaking,1,true,.nan).jaw.isFinite)
        precondition(pose(.listening,1,true,1).jaw == 0)
        let a = pose(.idle,0), b = pose(.waiting,0)
        precondition(a.interpolated(to:b,progress:-1).roll == a.roll)
        precondition(a.interpolated(to:b,progress:2).roll == b.roll)
        precondition(a.interpolated(to:b,progress:0.5).roll == b.roll/2)
        print("PASS 4 presets, customization persistence, 10 moods, 20,010 samples, motion reduction, gaze, blink, jaw and interpolation")
    }
}
