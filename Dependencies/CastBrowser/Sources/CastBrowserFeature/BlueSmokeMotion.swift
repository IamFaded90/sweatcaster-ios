import Foundation

/// Shared by the wallpaper and its settings status, so pauses cannot be silent.
enum BlueSmokeMotion: Equatable {
    case off, hidden, reducedMotion, reducedTransparency, lowPower, hot, moving, calm

    init(enabled: Bool, visible: Bool, active: Bool, reduceMotion: Bool,
         reduceTransparency: Bool, lowPower: Bool, hot: Bool, calm: Bool) {
        if !enabled { self = .off }
        else if reduceMotion { self = .reducedMotion }
        else if reduceTransparency { self = .reducedTransparency }
        else if lowPower { self = .lowPower }
        else if hot { self = .hot }
        else if !visible || !active { self = .hidden }
        else { self = calm ? .calm : .moving }
    }

    var isAnimating: Bool { self == .moving || self == .calm }
    var speed: Double { self == .calm ? 0.35 : isAnimating ? 1 : 0 }
    var interval: Double { self == .calm ? 1.0 / 8 : 1.0 / 12 }

    var description: String {
        switch self {
        case .off: "Baggrunden står stille. Slå bevægelse til for at se den blå røg bevæge sig."
        case .hidden: "Bevægelsen fortsætter, når appen er synlig igen."
        case .reducedMotion: "Sat på pause: Formindsk bevægelse er slået til i iPhones indstillinger."
        case .reducedTransparency: "Sat på pause: Formindsk gennemsigtighed er slået til i iPhones indstillinger."
        case .lowPower: "Sat på pause, mens iPhone bruger Energibesparende funktion."
        case .hot: "Sat på pause, mens telefonen køler af."
        case .moving: "Den blå røg bevæger sig i baggrunden. Du kan se den i eksemplet ovenfor."
        case .calm: "Den blå røg bevæger sig ekstra langsomt. Andre pynteanimationer er dæmpet."
        }
    }
}

/// Accumulates only visible time. Pausing or changing speed never jumps back to frame zero.
struct BlueSmokeClock {
    private(set) var elapsed: Double = 0
    private var anchor: Date?
    private var speed: Double = 0

    mutating func update(_ motion: BlueSmokeMotion, at date: Date) {
        elapsed = time(at: date)
        anchor = motion.isAnimating ? date : nil
        speed = motion.speed
    }

    func time(at date: Date) -> Double {
        elapsed + (anchor.map { max(0, date.timeIntervalSince($0)) * speed } ?? 0)
    }
}
