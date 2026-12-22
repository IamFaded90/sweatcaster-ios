import SwiftUI
import UIKit

/// Local sprite player. Each task belongs to one visible view and is cancelled
/// by SwiftUI on disappearance, owner change, motion preference or scene change.
struct YoungYNView: View {
    let mood: LabHumanMood
    let portrait: Bool
    var animate = true
    var mouthOpen: Double?
    var motion = 0.7
    var variant = "youngYN"
    var wake = false
    var preview: YNPose?

    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @AppStorage("Lab.characterLibrary.revision") private var revision = 0
    @State private var conserving = Self.limited
    @State private var memoryPressure = false
    @State private var frame: CGImage?
    @State private var coat: CGImage?
    @State private var facePose: YNPose = .full
    @State private var faceIndex = -1
    @State private var visibleVariant = ""

    private static var limited: Bool {
        let info = ProcessInfo.processInfo
        return info.isLowPowerModeEnabled || info.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    var body: some View {
        GeometryReader { proxy in
            let active = phase == .active && proxy.size.width > 0 && proxy.size.height > 0
            let request = YNPlayback(
                pose: preview ?? .forBot(mood, portrait: portrait, wake: wake),
                variant: variant, portrait: portrait,
                moving: animate && active && !reduced && !conserving && !memoryPressure,
                motion: motion, metered: false, thumbnail: min(proxy.size.width, proxy.size.height) < 100,
                revision: variant.hasPrefix("pack:") ? revision : 0
            )
            ZStack {
                if active, visibleVariant == variant, let frame {
                    let sprite = Image(decorative: frame, scale: 1).resizable().interpolation(.high).scaledToFit()
                    if let coat {
                        Image(decorative: coat, scale: 1).resizable().interpolation(.high).scaledToFit()
                            .overlay {
                                sprite.mask {
                                    MuseFace(pose: facePose, index: faceIndex)
                                        .fill(.white).blur(radius: min(proxy.size.width, proxy.size.height) * 0.008)
                                }
                            }
                    } else { sprite }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
            .id(active)
            .task(id: request) {
                guard active else {
                    frame = nil; coat = nil
                    return
                }
                await play(request)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            conserving = Self.limited
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            conserving = Self.limited
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            memoryPressure = true
        }
        .onChange(of: phase) { _, value in
            if value == .active { memoryPressure = false; conserving = Self.limited }
            else { frame = nil; coat = nil }
        }
        .onDisappear { frame = nil; coat = nil }
        .accessibilityHidden(true)
    }

    private func play(_ request: YNPlayback) async {
        let library = YNLibrary.shared
        let track = await library.track(request)
        guard !Task.isCancelled else { return }
        let animated = request.mayAnimate && track.sheets > 0
        let blackFur = !track.imported && track.folder.lastPathComponent == "standard"
        let pixels = request.thumbnail ? 216 : 800

        if !animated || visibleVariant != request.variant || frame == nil {
            let poster = await library.decode(track.file(nil), side: pixels)
            guard !Task.isCancelled else { return }
            let tinted = blackFur ? await library.museCoat(poster) : nil
            guard !Task.isCancelled else { return }
            coat = tinted
            faceIndex = -1
            facePose = track.pose
            visibleVariant = request.variant
            frame = poster.map { cropped($0, request: request, track: track) }
        }
        guard animated else { return }
        let interval = Duration.milliseconds(Int(1000 / request.framesPerSecond))
        let clock = ContinuousClock()
        var deadline = clock.now
        // The second half of the two supplied waking loops raises the arms
        // again. End at their resting position before handing back to idle.
        let count = track.pose == .waking && !track.imported && request.bundleName != "standard" ? 5 : track.sheets
        repeat {
            for index in 0..<count {
                guard let sheet = await library.decode(track.file(index), side: min(pixels, 480) * 3),
                      !Task.isCancelled else { return }
                let tinted = blackFur ? await library.museCoat(sheet) : nil
                let size = sheet.width / 3
                for cell in 0..<6 {
                    guard !Task.isCancelled, let cellImage = sheet.cropping(to: CGRect(
                        x: (cell % 3) * size, y: (cell / 3) * size, width: size, height: size
                    )) else { return }
                    coat = tinted?.cropping(to: CGRect(x:(cell % 3)*size, y:(cell / 3)*size, width:size, height:size))
                    facePose = track.pose
                    faceIndex = index * 6 + cell
                    frame = cropped(cellImage, request: request, track: track)
                    deadline = max(deadline + interval, clock.now)
                    do { try await clock.sleep(until: deadline) }
                    catch { return }
                }
            }
        } while track.pose.repeats && !Task.isCancelled
        // End a one-shot celebration on its final frame. A wake-up settles
        // naturally into the bot's resting pose rather than stretching forever.
        if (track.pose == .waking || track.pose == .waiting) && !Task.isCancelled {
            let rest = YNPlayback(pose: request.portrait || track.pose == .waiting ? .idle : .full, variant: request.variant,
                              portrait: request.portrait, moving: request.moving, motion: request.motion,
                              metered: false, thumbnail: request.thumbnail, revision: request.revision)
            await play(rest)
        }
    }

    private func cropped(_ image: CGImage, request: YNPlayback, track: YNLibrary.Track) -> CGImage {
        guard !track.imported else { return image }
        let size = CGFloat(image.width)
        if track.pose == .idle && request.bundleName == "youngYN" && request.portrait {
            return image.cropping(to: CGRect(x: 0.11 * size, y: 0, width: 0.78 * size, height: 0.78 * size)) ?? image
        }
        if !request.portrait && request.bundleName == "youngYN" {
            // Show the whole original figure in a tall studio panel without
            // reserving the empty columns around the sprite.
            if track.pose == .full {
                return image.cropping(to: CGRect(x: size * 0.28, y: 0, width: size * 0.44, height: size)) ?? image
            }
            if track.pose == .making {
                return image.cropping(to: CGRect(x: size * 0.12, y: 0, width: size * 0.76, height: size)) ?? image
            }
        }
        return image
    }
}

// Percent coordinates measured from the bundled sheets. The face is drawn from
// the unmodified frame. Keep the same aspect-fit square as the sprite.
private struct MuseFace: Shape {
    let pose: YNPose
    let index: Int

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let unit = side / 100
        let box = Self.bounds(pose,index)
        let x = rect.midX + (box.0 - 50) * unit
        let y = rect.midY + (box.1 - 50) * unit
        let w = box.2 * unit, h = box.3 * unit
        var path = Path()
        path.move(to:CGPoint(x:x, y:y-h/2))
        for sign: CGFloat in [1,-1] {
            let half = sign*w/2
            let top = CGPoint(x:x,y:y-h/2), bottom = CGPoint(x:x,y:y+h/2)
            let edge = CGPoint(x:x+half,y:y+h*0.06)
            let a = CGPoint(x:x+half*0.71,y:y-h/2), b = CGPoint(x:x+half,y:y-h*0.31)
            let c = CGPoint(x:x+half,y:y+h*0.46), d = CGPoint(x:x+half*0.65,y:y+h/2)
            if sign > 0 {
                path.addCurve(to:edge,control1:a,control2:b)
                path.addCurve(to:bottom,control1:c,control2:d)
            } else {
                path.addCurve(to:edge,control1:d,control2:c)
                path.addCurve(to:top,control1:b,control2:a)
            }
        }
        path.closeSubpath()
        return path
    }

    static func bounds(_ pose:YNPose,_ i:Int) -> (CGFloat,CGFloat,CGFloat,CGFloat) {
        if i >= 0, let points = centers[pose], i*2+1 < points.count {
            let x = points[i*2]/10, y = points[i*2+1]/10
            switch pose {
            case .idle: return (x,y,51,37)
            case .working: return (x,y,29,26)
            case .notes: return (x,y,31,26)
            case .making: return (x,y,31,23)
            case .waking: return (x,y,29,20)
            case .music: return (x,y,34,25)
            default: break
            }
        }
        if pose == .milestone && i >= 0 {
            let t = min(CGFloat(i)/54,1)
            let y: CGFloat = [39,39,39,39,39,39,39,39,38,38,38,37,37,36,35,35,34,34,33,34,36,36,36,36,36,35,33,30,28,26,26,26,25,25,25,24,24,24,24,24,24,24,24,25,25,25,25,26,26,26,27][min(i,50)]
            return (50-2*t,y,52-17*t,38-13*t)
        }
        if pose == .flip {
            if i < 14 { return (50,i < 9 ? 74 : i == 13 ? 82 : 77,35,25) }
            if i < 20 { return (50,100,36,30) }
            return (50,i < 32 ? 41 : i < 41 ? 45 : i < 44 ? 34 : 27,36,26)
        }
        switch pose {
        case .idle: return (50,39,51,37)
        case .working: return (45,41,29,26)
        case .notes: return (48,42,31,26)
        case .waking: return (50,19,29,20)
        case .sleeping: return (70,53,30,32)
        case .confused: return (44,40,40,32)
        case .curious,.calling,.valentine: return (53,26,32,25)
        case .birthday: return (51,32,31,25)
        case .newYear: return (47,31,31,25)
        case .music,.milestone: return (49,27,35,25)
        default: return (50,26,34,25)
        }
    }

    private static let centers: [YNPose:[CGFloat]] = [
        .idle: [
            500,390,500,390,501,390,501,390,502,390,502,390,502,390,502,390,501,390,501,390,
            500,390,498,391,496,392,491,394,475,395,466,394,447,392,418,386,410,384,396,382,
            382,380,379,380,373,380,367,381,366,381,365,382,364,383,365,383,368,385,382,388,
            393,388,421,389,461,391,473,391,492,391,515,390,520,391,529,390,540,390,543,389,
            548,389,552,387,553,386,554,384,556,382,556,381,557,380,557,379,557,379,557,379,
            556,380,555,381,552,383,540,386,535,386,524,388,512,390,509,390,505,391,501,391,
        ],
        .working: [
            450,410,450,411,450,412,450,412,450,412,450,411,451,412,451,414,452,415,452,415,
            450,415,445,414,443,413,442,412,444,410,445,409,449,408,454,411,456,413,457,413,
            456,410,456,409,453,406,450,403,450,402,450,403,454,414,456,416,460,429,464,436,
            463,433,459,420,454,403,453,399,451,391,450,387,449,386,449,386,449,387,449,387,
            448,386,447,382,447,381,446,379,449,379,450,380,454,385,459,393,461,398,462,403,
            458,408,457,407,452,405,446,403,444,402,443,400,444,399,446,399,450,402,454,406,
        ],
        .notes: [
            480,420,480,420,480,420,481,420,481,420,481,420,481,420,480,420,480,420,479,420,
            479,421,478,421,478,421,477,421,477,421,477,421,476,421,476,421,476,421,476,421,
            475,421,475,421,475,421,475,421,474,421,474,419,470,411,468,406,464,394,455,378,
            452,373,447,359,442,353,442,352,442,352,442,352,442,352,442,352,442,352,443,353,
            445,357,452,367,454,372,460,384,466,402,467,408,471,419,474,428,475,430,476,432,
            476,433,476,433,476,433,476,433,476,433,476,433,475,433,475,433,475,433,474,433,
        ],
        .making: [
            500,260,500,260,500,260,500,260,500,260,500,260,499,261,499,261,498,261,498,261,
            499,261,502,263,505,263,513,263,528,262,533,263,541,264,546,265,546,266,545,267,
            540,268,539,269,535,270,531,270,529,270,526,270,521,271,520,270,518,270,517,269,
            517,268,518,267,521,266,522,265,524,265,523,264,520,264,513,265,490,268,485,269,
            477,270,465,269,462,269,458,268,457,267,458,266,461,266,467,264,470,263,475,263,
            480,263,481,263,483,263,486,263,487,263,488,262,489,262,490,262,490,261,490,260,
        ],
        .waking: [
            500,190,500,188,500,187,500,186,500,185,500,183,500,183,500,182,500,181,500,181,
            500,181,500,181,500,181,500,182,500,183,500,184,500,185,500,186,500,187,500,189,
            500,194,500,195,500,197,499,201,499,205,499,212,499,226,499,231,499,241,498,248,
            498,248,498,247,498,245,498,244,498,243,498,241,498,241,498,240,498,239,498,239,
            498,239,498,240,498,240,498,241,498,242,498,243,498,245,498,235,498,232,498,226,
            498,217,499,214,499,208,499,203,499,201,499,198,500,194,500,193,500,191,500,188,
        ],
        .music: [
            500,270,521,271,547,274,555,275,565,278,575,280,575,280,571,279,559,275,554,274,
            544,272,532,271,531,271,534,271,548,273,554,274,564,277,571,278,564,276,550,272,
            522,270,511,270,489,270,458,272,450,273,435,275,420,278,418,279,417,279,426,276,
            431,275,451,271,479,269,489,268,511,268,543,271,552,273,569,276,586,281,590,282,
            592,283,587,281,583,280,573,276,552,272,544,270,527,269,498,268,488,269,469,270,
            445,272,439,273,429,275,423,275,424,275,429,273,443,270,451,269,465,267,486,266,
        ],
    ]
}
