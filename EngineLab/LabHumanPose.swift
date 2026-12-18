import Foundation

enum LabHumanMood: String, CaseIterable, Sendable {
    case idle, typing, working, answering, waiting, finished, paused, speaking, listening, failed
}

/// Peak xyz displacements of the MakeHuman CC0 FaceUnits01 landmarks (milli-units).
/// Points belong to the actor's left side, on screen right. X is reflected for the opposite side.
/// Base: makehumancommunity/makehuman makehuman/data/3dobjs/base.obj (CC0), SHA256
/// 8e761e6624b8f54536409135d1636da63b32486a90d4897f84e121d144f6fb4c.
/// Mika Suominen, https://files.makehumancommunity.org/functional/faceunits01.zip
/// d113107bd7eb59f3af4df6fc0ec29bfcc593f496d0b336aec14f086a80ce7146, CC0.
/// Preserve the motion ranges, but use an independent, low-cost portrait instead of
/// allocating the full human mesh and 52 sets of morph targets alongside the local LLM.
enum LabHumanRig {
    static let eyeBlink       = SIMD3<Double>(0,-155,-8)   // 14817
    static let eyeWide        = SIMD3<Double>(-2,39,-3)    // 14846
    static let eyeSquint      = SIMD3<Double>(-3,35,18)    // 14836
    static let eyeLookOut     = SIMD3<Double>(54,1,-19)    // 14634
    static let eyeLookDown    = SIMD3<Double>(-2,-31,-36)  // 14645
    static let eyeLookUp      = SIMD3<Double>(0,28,-8)     // 14607
    static let browInnerUp    = SIMD3<Double>(0,52,0)      // 208
    static let browOuterUp    = SIMD3<Double>(3,67,-19)    // 6982
    static let browDown       = SIMD3<Double>(-33,-60,12)  // 6996
    static let cheekSquint    = SIMD3<Double>(4,89,-9)     // 11765
    static let smileLeft      = SIMD3<Double>(97,142,-73)  // 7301
    static let smileRight     = SIMD3<Double>(-92,135,-77) // 560
    static let frown          = SIMD3<Double>(16,-65,0)    // 11758
    static let jawOpen        = SIMD3<Double>(4,-337,-191) // 495
}

/// Deterministic local animation, driven by task state. Inputs are seconds and unit values.
/// Reuses the pose vocabulary and gaze limits from Kilde/Kode/01 styles-BP6hY6XX
/// and GlobalSearch-DwC1xxwm, plus staged blinking from Kode/02 main-app.cjs.
struct LabHumanPose: Equatable, Sendable {
    var yaw = 0.0, pitch = 0.0, roll = 0.0
    var gazeX = 0.0, gazeY = 0.0, blink = 0.0
    var inner = 0.0, outer = 0.0, asymmetric = 0.0, concentration = 0.0
    var smile = 0.0, jaw = 0.0, squint = 0.0, surprise = 0.0
    var breath = 0.0
    static func sample(_ mood: LabHumanMood, time: Double, elapsed: Double, energy: LabHumanStyle.Energy,
                       mouthOpen: Double?, moving: Bool) -> Self {
        let pace: Double = energy == .calm ? 0.77 : (energy == .spirited ? 1.21 : 1)
        let t = moving ? max(0,time) * pace : 0
        let e = moving ? max(0,elapsed) : 5
        var p = Self()
        let looking = moving && mood != .paused
        let wander = looking ? sin(t * 1.4) * 0.34 + sin(t * 2.3) * 0.14 : 0
        let wave = looking ? sin(t * 1.65) : 0
        switch mood {
        case .idle:
            p.smile = 0.36
            p.yaw = wander * 8; p.gazeX = wander
            p.gazeY = wave * 0.20; p.roll = wave * 1.5
        case .typing:
            p.pitch = 5; p.roll = -4; p.yaw = wander * 4
            p.gazeY = 0.94; p.gazeX = wander * 0.9
            p.smile = 0.20; p.inner = 0.20
        case .working:
            p.yaw = 5 + wander * 2; p.pitch = -2; p.roll = 1
            p.concentration = 0.45; p.squint = 0.19
            p.gazeY = -0.65; p.gazeX = looking ? sin(t*2.9)*0.63 : 0
        case .answering:
            p.gazeY = 0.46; p.gazeX = wander * 0.6
            p.smile = 0.43; p.outer = 0.20; p.pitch = 2
        case .waiting:
            p.roll = -8; p.outer = 0.35; p.inner = 0.58; p.asymmetric = 0.55
            p.surprise = 0.40; p.yaw = 3; p.smile = 0.08
        case .finished:
            let ramp = min(e/1.3,1)
            p.pitch = ramp < 1 ? 6 * sin(ramp*Double.pi*2) * (1-ramp) : 0
            p.smile = 0.89 - 0.38*ramp; p.squint = 0.41 - 0.2*ramp
            p.jaw = (1-ramp)*0.28; p.outer = 0.22*(1-ramp)
            p.gazeX = wander * ramp; p.roll = 2 + wave
        case .paused:
            p.inner = 0.2; p.gazeY = 0.26; p.squint = 0.25
        case .listening:
            p.yaw = 4; p.roll = -4; p.gazeX = -0.18
            p.pitch = wave*1.6; p.inner = 0.34; p.smile = 0.19
        case .speaking:
            p.smile = 0.36; p.yaw = wander*5; p.outer = 0.23 + wave * 0.15
            p.pitch = wave*1.8
            let cycle = 0.28 + 0.19*sin(t*19.7) + 0.18*sin(t*12.7)
            let level = mouthOpen?.isFinite == true ? mouthOpen ?? 0 : cycle
            p.jaw = moving ? min(1,max(0,level)) : 0.18
        case .failed:
            p.inner = 0.85; p.smile = -0.45; p.pitch = 3; p.gazeY = 0.18
        }
        if looking {
            p.breath = wave * 1.2
            let cycle = t.truncatingRemainder(dividingBy:14.4)
            for start in [2.4,6.8,7.18,12.7] {
                let b = cycle - start
                if b >= 0 && b < 0.19 {
                    let f = min(1, max(0, min(b/0.067, (0.19-b)/0.101)))
                    p.blink = f*f*(3-2*f)
                }
            }
        }
        return p
    }
    func interpolated(to next:Self, progress:Double) -> Self {
        let x = min(1,max(0,progress))
        let mix = x*x*(3-2*x)
        func blend(_ a:Double,_ b:Double) -> Double { a + mix*(b-a) }
        return Self(yaw:blend(yaw,next.yaw), pitch:blend(pitch,next.pitch), roll:blend(roll,next.roll),
                    gazeX:blend(gazeX,next.gazeX), gazeY:blend(gazeY,next.gazeY), blink:next.blink,
                    inner:blend(inner,next.inner), outer:blend(outer,next.outer),
                    asymmetric:blend(asymmetric,next.asymmetric), concentration:blend(concentration,next.concentration),
                    smile:blend(smile,next.smile), jaw:blend(jaw,next.jaw), squint:blend(squint,next.squint),
                    surprise:blend(surprise,next.surprise), breath:next.breath)
    }
}
