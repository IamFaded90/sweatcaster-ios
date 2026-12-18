import SwiftUI

/// A layered, resolution-independent portrait with separate joints for the neck,
/// eyelids, pupils, brows, cheeks and jaw. Canvas draws nothing outside the badge.
struct LabHumanPortrait: View {
    let style: LabHumanStyle
    let pose: LabHumanPose
    var body: some View {
        Canvas { context,size in
            context.scaleBy(x:size.width/200,y:size.height/200)
            PortraitPainter(s:style,p:pose).paint(context)
        }
    }
}

private struct PortraitPainter {
    typealias Rig = LabHumanRig
    let s: LabHumanStyle
    let p: LabHumanPose
    private var skin: [Color] {
        switch s.skin {
        case .porcelain: return ramp(0xffefd7,0xfccbad,0xc57767)
        case .peach: return ramp(0xffdfb8,0xf7b38c,0xa95150)
        case .olive: return ramp(0xffdaa4,0xe89c67,0x964132)
        case .bronze: return ramp(0xffc888,0xcd8052,0x75312e)
        case .umber: return ramp(0xda9661,0x965132,0x4d201c)
        case .cocoa: return ramp(0xb67856,0x703829,0x36181d)
        }
    }
    private var locks: [Color] {
        switch s.hairColor {
        case .copper: return ramp(0xffac5b,0xbb431e,0x50132c)
        case .chestnut: return ramp(0xbf774b,0x683523,0x2d1927)
        case .ink: return ramp(0x5c5276,0x302339,0x120f20)
        case .honey: return ramp(0xffefa4,0xf3b754,0x86412a)
        case .silver: return ramp(0xffffff,0xc8d4e5,0x645e80)
        }
    }
    private var fabric: [Color] {
        switch s.outfit {
        case .lavender: return ramp(0xf5ebff,0xb79af6,0x58419e)
        case .mint: return ramp(0xbefff1,0x5ed3b2,0x10726a)
        case .apricot: return ramp(0xffedb5,0xff945d,0xaa364a)
        case .denim: return ramp(0xcbf0ff,0x5ea7ec,0x294189)
        case .midnight: return ramp(0x9aa7cf,0x394467,0x151b34)
        }
    }
    private var iris: Color {
        switch s.iris {
        case .almond: return rgb(0xb26734)
        case .hazel: return rgb(0xe4b159)
        case .jade: return rgb(0x4bb39d)
        case .ocean: return rgb(0x489cde)
        case .slate: return rgb(0x9faac4)
        }
    }
    private func rgb(_ value:Int) -> Color {
        Color(red:Double(value >> 16)/255,green:Double((value >> 8) & 255)/255,blue:Double(value & 255)/255)
    }
    private func ramp(_ a:Int,_ b:Int,_ c:Int) -> [Color] { [rgb(a),rgb(b),rgb(c)] }
    private func pt(_ x:Double,_ y:Double) -> CGPoint { CGPoint(x:x,y:y) }
    private func oval(_ x:Double,_ y:Double,_ rx:Double,_ ry:Double) -> Path {
        Path(ellipseIn:CGRect(x:x-rx,y:y-ry,width:rx*2,height:ry*2))
    }
    private func curve(_ x:Double,_ y:Double,_ a:Double,_ b:Double,_ u:Double,_ v:Double,_ endX:Double,_ endY:Double) -> Path {
        var path = Path()
        path.move(to:pt(x,y))
        path.addCurve(to:pt(endX,endY),control1:pt(a,b),control2:pt(u,v))
        return path
    }
    private func wash(_ colors:[Color],_ x:Double,_ y:Double,_ radius:Double) -> GraphicsContext.Shading {
        .radialGradient(Gradient(colors:colors),center:pt(x,y),startRadius:0,endRadius:radius)
    }
    private func stroke(_ c:inout GraphicsContext,_ path:Path,_ color:Color,_ width:Double) {
        c.stroke(path,with:.color(color),style:StrokeStyle(lineWidth:width,lineCap:.round))
    }
    private var turn: Double { sin(p.yaw * .pi / 180) }
    private var tilt: Double { sin(p.pitch * .pi / 180) }

    func paint(_ context: GraphicsContext) {
        var c = context
        let cloth = fabric, hair = locks, complexion = skin
        let badge = oval(100,100,99,99)
        c.clip(to:badge)
        c.fill(badge,with:wash([cloth[0],cloth[1],cloth[2]],65,57,148))
        c.translateBy(x:0,y:p.breath*0.52)
        if s.hair == .waves || s.hair == .bob {
            c.fill(oval(100,97,77,s.hair == .waves ? 95 : 76),with:wash(hair,49,49,112))
        }
        c.fill(oval(100,210,84,55),with:wash(cloth,48,173,110))
        c.fill(oval(100,160,29,20),with:.color(cloth[2]))
        c.fill(oval(100,151,20,23),with:wash(complexion,90,178,28))
        stroke(&c,curve(68,160,70,190,130,190,132,160),cloth[0].opacity(0.7),4)
        var head = c
        head.translateBy(x:100,y:126+p.breath*0.48)
        head.rotate(by:.degrees(p.roll))
        head.translateBy(x:-100,y:-126)
        let base = s.face == .round ? 65.0 : 61.0
        let jawWidth = s.face == .angular ? 54.0 : (s.face == .round ? 60.0 : 43.0)
        let chin = 159 - Rig.jawOpen.y * p.jaw * 0.023 + tilt*22
        for sign in [-1.0,1.0] {
            let x = 100 + sign*base
            head.fill(oval(x,105,12,17),with:wash(complexion,x-5,95,24))
            head.fill(oval(x,106,7,10),with:.color(complexion[2].opacity(0.65)))
        }
        var face = curve(100,20,146,20,100+base,53,100+base,98)
        face.addCurve(to:pt(100+turn*53,chin),control1:pt(100+base,136),control2:pt(100+jawWidth,chin-4))
        face.addCurve(to:pt(100-base,98),control1:pt(100-jawWidth,chin-4),control2:pt(100-base,136))
        face.addCurve(to:pt(100,20),control1:pt(100-base,53),control2:pt(54,20))
        head.fill(face,with:wash(complexion,84,83,86))
        var features = head
        features.clip(to:face)
        features.translateBy(x:turn*49,y:tilt*41)
        if s.beard {
            var beard = curve(36,97,49,124,62,132,85,125)
            beard.addQuadCurve(to:pt(115,125),control:pt(100,121))
            beard.addQuadCurve(to:pt(164,97),control:pt(148,136))
            beard.addLine(to:pt(164,180))
            beard.addLine(to:pt(36,180))
            features.fill(beard,with:wash(hair.map{$0.opacity(0.76)},96,130,34))
        }
        for side in [-1.0,1.0] {
            let x = 100 + side*34
            let y = 116 - Rig.cheekSquint.y*max(0,p.smile)*0.043
            features.fill(oval(x,y,21,15),with:wash([rgb(0xff4c5a).opacity(0.39),.clear],x,y,19))
            if s.freckles {
                for (dx,dy) in [(-8.0,1.0),(-3,-3),(3,2),(8,-1),(0,5)] {
                    features.fill(oval(x+dx*side,y+dy,1.25,1.15),with:.color(rgb(0x883b20).opacity(0.54)))
                }
            }
            eye(&features,side:side,brow:hair[2])
        }
        let nose = 100 + turn*19
        features.fill(oval(nose,115,9,7),with:wash([complexion[0],complexion[1],complexion[2]],nose-2,112,10))
        stroke(&features,curve(nose-5,120,nose-3,122,nose+3,122,nose+5,120),rgb(0x562330).opacity(0.48),1.6)
        mouth(&features)
        if s.glasses {
            for x in [73.0,127.0] {
                stroke(&features,oval(x,97,23,20),rgb(0x242139),3.3)
                stroke(&features,curve(x-17,94,x-16,89,x-14,87,x-10,85),.white.opacity(0.75),2.3)
            }
            stroke(&features,curve(96,96,98,93,102,93,104,96),rgb(0x242139),3)
        }
        hairline(&head,hair)
        stroke(&c,badge,.white.opacity(0.25),2)
    }

    private func eye(_ c:inout GraphicsContext, side:Double, brow:Color) {
        let x = 100 + side*27
        let y = 97.0
        let lash = rgb(0x2a1322)
        let open = 1 + Rig.eyeBlink.y * p.blink / 155
        let size = 13 + Rig.eyeWide.y*0.077*p.surprise - Rig.eyeSquint.y*0.11*p.squint
        let h = size*open
        let base = y + 3*(1-open)
        let upper = curve(x-17,base+2,x-13,base-h*1.52,x+12,base-h*1.52,x+17,base+2)
        if h > 0.1 {
            var outline = upper
            outline.addCurve(to:pt(x-17,base+2),control1:pt(x+14,base+h*1.27),control2:pt(x-14,base+h*1.27))
            var lens = c
            lens.clip(to:outline)
            lens.fill(outline,with:wash([.white,rgb(0xfffaf5),rgb(0xb9a8b1)],x,y+5,19))
            let u = x + Rig.eyeLookOut.x*0.098*p.gazeX - side
            let v = y + (p.gazeY > 0 ? -Rig.eyeLookDown.y : Rig.eyeLookUp.y)*0.118*p.gazeY
            let dark = rgb(0x191120)
            lens.fill(oval(u,v,11.3,12.9),with:wash([iris,iris,dark],u,v+8,15))
            stroke(&lens,oval(u,v,11.3,12.9),dark,1.65)
            lens.fill(oval(u,v-0.8,7.3,8.5),with:.color(dark))
            lens.fill(oval(u-4.1,v-5,3.2,3.2),with:.color(.white))
            lens.fill(oval(u+4,v+4,1.25,1.25),with:.color(.white.opacity(0.87)))
        }
        stroke(&c,upper,lash,3.2)
        let lift = Rig.browInnerUp.y*p.inner + Rig.browDown.y*p.concentration
        let arch = Rig.browOuterUp.y*(p.outer + side*p.asymmetric)
        let a = x-side*13
        let b = 73-lift*0.115
        let d = 72-arch*0.105
        var browPath = curve(a,b,x-side*5,b-9,x+side*9,d-10,x+side*17,d+1)
        browPath.addCurve(to:pt(a,b),control1:pt(x+side*1,d-5),control2:pt(x-side*10,b+7))
        c.fill(browPath,with:.color(brow))
    }

    private func mouth(_ c:inout GraphicsContext) {
        let grin = max(0,p.smile)
        let concern = max(0,-p.smile)
        let l = 87 + Rig.smileRight.x*grin*0.062
        let r = 113 + Rig.smileLeft.x*grin*0.062
        let y = 134 - Rig.frown.y*concern*0.14
        let a = y - Rig.smileRight.y*grin*0.079
        let b = y - Rig.smileLeft.y*grin*0.079
        let bottom = 134 - Rig.jawOpen.y*p.jaw*0.055
        let lip = curve(l,a,94,136,106,136,r,b)
        var path = lip
        path.addCurve(to:pt(l,a),control1:pt(106,bottom+1),control2:pt(94,bottom+1))
        let color = rgb(0x641d2f)
        if p.jaw > 0.06 {
            c.fill(path,with:.color(color))
            var inside = c
            inside.clip(to:path)
            inside.fill(oval(100,132,16,6),with:.color(rgb(0xfff6e5)))
            inside.fill(oval(100,bottom,11,6),with:.color(rgb(0xf78280)))
        }
        stroke(&c,lip,color,2.7)
    }

    private func hairline(_ c:inout GraphicsContext,_ hair:[Color]) {
        c.translateBy(x:turn*22,y:tilt*20)
        switch s.hair {
        case .waves:
            c.fill(oval(62,47,37,29),with:wash(hair,46,32,49))
            c.fill(oval(120,35,45,29),with:wash(hair,112,24,49))
            let sweep = curve(30,114,14,10,78,0,124,20)
            var bang = sweep
            bang.addCurve(to:pt(30,114),control1:pt(104,62),control2:pt(53,38))
            c.fill(bang,with:wash(hair,61,24,57))
            var side = curve(111,25,154,3,179,56,163,116)
            side.addCurve(to:pt(111,25),control1:pt(158,58),control2:pt(134,78))
            c.fill(side,with:wash(hair,129,24,53))
            stroke(&c,curve(36,79,51,38,86,59,103,30),hair[0].opacity(0.64),3.8)
            stroke(&c,curve(121,31,132,55,147,51,156,72),hair[0].opacity(0.6),2.5)
            stroke(&c,curve(31,83,19,116,43,123,24,149),hair[1],8)
        case .curls:
            for (x,y,r) in [(39.0,69.0,16.0),(160,67,16),(44,46,18),(148,44,22),
                            (66,31,22),(119,26,23),(95,24,23),(65,47,19),(130,45,18),(90,45,20),(108,39,14)] {
                c.fill(oval(x,y,r,r),with:wash(hair,x-r*0.46,y-r*0.75,r*1.45))
            }
        case .bob:
            var fringe = curve(32,106,19,-22,180,-25,168,113)
            fringe.addLine(to:pt(152,74))
            fringe.addLine(to:pt(147,50))
            fringe.addLine(to:pt(141,62))
            fringe.addLine(to:pt(80,58))
            fringe.addLine(to:pt(76,46))
            fringe.addLine(to:pt(71,58))
            fringe.addLine(to:pt(52,56))
            c.fill(fringe,with:wash(hair,74,28,69))
            stroke(&c,curve(51,46,59,34,81,27,99,28),hair[0].opacity(0.5),5)
        case .crest:
            var cap = curve(39,87,18,14,106,8,152,12)
            cap.addCurve(to:pt(161,90),control1:pt(149,41),control2:pt(182,33))
            cap.addQuadCurve(to:pt(129,43),control:pt(151,54))
            cap.addCurve(to:pt(39,87),control1:pt(100,76),control2:pt(54,23))
            c.fill(cap,with:wash(hair,78,23,57))
            stroke(&c,curve(50,53,69,32,93,62,132,26),hair[0].opacity(0.49),4.6)
        case .shaved:
            break
        }
    }
}
