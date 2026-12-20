import SwiftUI

/// A local character. Its expression follows the app, never a camera or a model poll.
struct LabCompanion: View {
    typealias Mood = LabHumanMood
    let look: LabLook
    let mood: Mood
    var animate = true
    var appearance: LabHumanStyle? = nil
    var mouthOpen: Double? = nil
    var variant: String = "classic"
    var motion = 0.7
    var wake = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @State private var prior: LabHumanPose?
    @State private var changed: Double = 0

    private var moving: Bool { animate && motion > 0 && !reduced && phase == .active && mood != .paused }
    private var style: LabHumanStyle { appearance ?? .preset(look) }

    private func sample(_ state:Mood, at now:Double) -> LabHumanPose {
        let age = now - changed
        let pose = LabHumanPose.sample(state,time:now * (0.65 + 0.5 * motion),elapsed:age,energy:style.energy,
                                       mouthOpen:mouthOpen,moving:moving)
        if moving, age < 0.24, let prior {
            return prior.interpolated(to:pose,progress:age/0.24)
        }
        return pose
    }
    var body: some View {
        Group {
            if variant != "classic" {
                YoungYNView(mood: mood, portrait: true, animate: animate, mouthOpen: mouthOpen,
                            motion: motion, variant: variant, wake: wake && mood == .idle)
            } else if moving {
                TimelineView(.animation(minimumInterval:1.0/20)) { _ in
                    LabHumanPortrait(style:style,pose:sample(mood,at:ProcessInfo.processInfo.systemUptime))
                }
            } else {
                LabHumanPortrait(style:style,pose:sample(mood,at:0))
            }
        }
        .frame(width:68,height:68)
        .accessibilityHidden(true)
        .onChange(of:mood) { old,_ in
            let now = ProcessInfo.processInfo.systemUptime
            prior = moving && variant == "classic" ? sample(old,at:now) : nil
            changed = now
        }
    }
}

struct LabHumanEditor: View {
    let look: LabLook
    @Binding var appearance: LabHumanStyle?
    var motion = 0.7
    @State private var preview: LabHumanMood = .idle

    private func field<T>(_ key: WritableKeyPath<LabHumanStyle,T>) -> Binding<T> {
        Binding(get:{ (appearance ?? .preset(look))[keyPath:key] },set:{ value in
            var next = appearance ?? .preset(look)
            next[keyPath:key] = value
            appearance = next
        })
    }

    private func menu<T:CaseIterable & Hashable>(_ title:String,_ key:WritableKeyPath<LabHumanStyle,T>,
                                                _ labels:[T:String]) -> some View {
        Picker(title,selection:field(key)) {
            ForEach(Array(T.allCases),id:\.self) { value in Text(labels[value] ?? "").tag(value) }
        }.pickerStyle(.menu)
    }

    var body: some View {
        Section("Udseende") {
            VStack {
                LabCompanion(look:look,mood:preview,appearance:appearance,motion:motion)
                    .scaleEffect(1.95).frame(maxWidth:.infinity,minHeight:143)
                Picker("Prøv et udtryk",selection:$preview) {
                    Text("Klar").tag(LabHumanMood.idle)
                    Text("Lytter").tag(LabHumanMood.listening)
                    Text("Tænker").tag(LabHumanMood.working)
                    Text("Taler").tag(LabHumanMood.speaking)
                }.pickerStyle(.segmented)
            }
            Group {
                menu("Ansigt",\.face,[.soft:"Blødt",.angular:"Markeret",.round:"Rundt"])
                menu("Frisure",\.hair,[.waves:"Bølger",.curls:"Krøller",.bob:"Page",.crest:"Kort",.shaved:"Barberet"])
                menu("Hårfarve",\.hairColor,[.copper:"Kobber",.chestnut:"Kastanje",.ink:"Sort",.honey:"Honning",.silver:"Sølv"])
                menu("Hudtone",\.skin,[.porcelain:"Porcelæn",.peach:"Fersken",.olive:"Oliven",
                                       .bronze:"Bronze",.umber:"Umbrabrun",.cocoa:"Kakao"])
                menu("Øjne",\.iris,[.almond:"Brune",.hazel:"Nøddebrune",.jade:"Grønne",.ocean:"Blå",.slate:"Grå"])
                menu("Trøje",\.outfit,[.lavender:"Lavendel",.mint:"Mint",.apricot:"Abrikos",.denim:"Blå",.midnight:"Midnat"])
                menu("Bevægelser",\.energy,[.calm:"Rolige",.natural:"Naturlige",.spirited:"Livlige"])
            }
            Toggle("Fregner",isOn:field(\.freckles))
            Toggle("Briller",isOn:field(\.glasses))
            Toggle("Skæg",isOn:field(\.beard))
            if appearance != nil {
                Button("Gendan figurens udseende") { appearance = nil }
            }
        }
    }
}
