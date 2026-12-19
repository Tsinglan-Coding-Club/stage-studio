import AppKit

extension HotpotRenderer {
    func drawBackground(_ rect: CGRect) {
        pen.fill(rect, Ink.navy)
        guard !layout.expanded else { return }
        c.saveGState(); defer { c.restoreGState() }
        c.clip(to: CGRect(x: rect.minX+rect.width*(1828/2560), y: rect.minY, width: rect.width*(732/2560), height: rect.height))
        let colors = [Ink.color(0x112740).cgColor, Ink.color(0x1D213F).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors:colors, locations:[0,1]) {
            c.drawLinearGradient(gradient, start:.init(x:rect.midX,y:rect.minY),end:.init(x:rect.midX,y:rect.maxY),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        }
        pen.line([.init(x:1829,y:40),.init(x:1829,y:759)],Ink.color(0x516283,0.34),3)
    }
    func drawMarker(_ index: Int, rect r: CGRect, pulse: Double) {
        guard index < 3 else { return }
        let accent = Ink.accents[index]
        let player = s.players.indices.contains(index) ? s.players[index] : RhythmPlayerSnapshot()
        let center = r.midY, factor = min(1.27, r.height/218)
        c.saveGState(); defer { c.restoreGState() }
        c.translateBy(x:r.minX, y:center); c.scaleBy(x:r.width/238, y:1)
        pen.fill(CGRect(x:0,y:-r.height/2,width:238,height:r.height-3), Ink.color(0x11253E))
        pen.fill(CGRect(x:0,y:-r.height/2,width:11,height:r.height-3), accent)
        if pulse > 0.001 { pen.fill(CGRect(x:11,y:-r.height/2,width:227,height:r.height-3), accent.withAlphaComponent(0.35*pulse)) }
        let dy = -46*factor, diameter = 63.0 + pulse*14
        pen.oval(.init(x:61-diameter/2,y:dy-diameter/2,width:diameter,height:diameter),accent)
        ScoreLettering.draw(["A","B","C"][index], in:c, rect:.init(x:32,y:dy-24,width:58,height:52),color:Ink.ivory,outline:Ink.navy)
        let icon = "ingredient.\(index)", cut = "slice.\(index)"
        if !visuals.neutral && !style.hidden.contains("ingredient") && !style.hidden.contains(icon) {
            let custom = style.images[icon] ?? style.images["ingredient"]
            let normal = style.originals[icon] ?? EnsembleArt.asset(icon)
            let sliced = style.images[cut] ?? style.originals[cut] ?? EnsembleArt.asset(cut)
            let picture = custom ?? (index == 0 ? sliced : normal)
            if let picture { pen.image(picture, CGRect(x:104, y:dy-48,width:102,height:98)) }
        } else {
            pen.oval(CGRect(x:124,y:dy-15,width:55,height:31), accent)
            pen.line([CGPoint(x:177,y:dy),CGPoint(x:177,y:dy-43)],accent,5)
        }
        let statusFrame = CGRect(x:19, y:9*factor, width:198, height:61*factor)
        if player.outcome == .failure {
            pen.label(config.cues.text("本轮结束", "Round over"),statusFrame,size:32,Ink.ivory)
        } else if let time = player.joinTime, s.formalStart != nil, time > s.time + 0.0001,
                  time > (s.formalStart ?? time)+0.01 {
            let remaining = max(1,Int(ceil(layout.map.beat(atTime: time)-layout.now-1e-7)))
            let bars = max(1, Int(ceil(Double(remaining)/Double(config.beatsPerBar))))
            let text = remaining > config.beatsPerBar
                ? config.cues.text("\(bars) 小节后", "In \(bars) bars")
                : config.cues.text("\(remaining) 拍后", remaining == 1 ? "In 1 beat" : "In \(remaining) beats")
            pen.label(text, statusFrame, size:29,accent)
        } else {
            ScoreLettering.draw("×\(player.combo)",in:c,rect:statusFrame,color:accent)
        }
    }
    func drawLights(_ r: CGRect, value: Double?) {
        c.saveGState(); defer { c.restoreGState() }
        c.translateBy(x:r.minX,y:r.minY); c.scaleBy(x:r.width/420,y:r.height/184)
        let neutral = Ink.color(0x8BA5C3)
        let title = rhythmPercent(value)
        ScoreLettering.draw(title,in:c,rect:CGRect(x:0,y:5,width:420,height:70),color:value == nil ? neutral : Ink.gold)
        func wave(_ x: CGFloat) -> CGFloat { 129 + 18 * sin(x/66.5 - 0.24) }
        for j in -2...2 {
            let pts = (0...72).map { k -> CGPoint in let x = Double(k) * 5.55 + 10; return .init(x:x,y:wave(x)+Double(j)*14) }
            pen.line(pts,Ink.color(0x577698,0.72),2.9)
        }
        let heights: [Double] = [16,3,-10,0,14,4,-10,-18,8,0]
        let count = Int(((value ?? 0)*10).rounded())
        for i in 0..<10 {
            let x = Double(i)*38+36, y = wave(x)+heights[i]
            if i < count {
                pen.oval(.init(x:x-20,y:y-20,width:40,height:40),Ink.gold.withAlphaComponent(0.14))
                pen.oval(.init(x:x-12.5,y:y-12.5,width:25,height:25),Ink.color(0xFFCB58),stroke:Ink.ivory,width:3.5)
                pen.oval(.init(x:x-6,y:y-6,width:7,height:7),.white)
            } else {
                pen.oval(.init(x:x-12.5,y:y-12.5,width:25,height:25),Ink.color(0x142842),stroke:neutral.withAlphaComponent(value == nil ? 0.55 : 0.87),width:3.5)
            }
        }
    }
    func drawFlame(_ rect: CGRect) {
        c.saveGState(); defer { c.restoreGState() }
        c.translateBy(x:rect.midX,y:rect.midY); c.scaleBy(x:rect.width/332,y:rect.height/66)
        pen.oval(.init(x:-202,y:23,width:404,height:29),Ink.color(0x080E23,0.7))
        pen.fill(.init(x:-142,y:19,width:284,height:11),Ink.color(0xF19A41),radius:5)
        for j in 0..<11 {
            let x = Double(j-5)*25, h = 34 + sin(s.time*10+Double(j)*1.75)*8
            let p = CGMutablePath()
            p.move(to:.init(x:x, y:20)); p.addCurve(to:.init(x:x+6,y:20-h),control1:.init(x:x-20,y:20),control2:.init(x:x-12,y:10-h*0.6))
            p.addCurve(to:.init(x:x,y:20),control1:.init(x:x+5,y:6),control2:.init(x:x+22,y:8))
            pen.path(p,Ink.color(0xF65B26),fill:true)
            pen.oval(.init(x:x-5,y:6,width:11,height:13),Ink.gold)
        }
    }
    func drawBubbles(_ r: CGRect) {
        for j in 0..<6 {
            let phase = (s.time*0.86+Double(j)*0.21).truncatingRemainder(dividingBy:1)
            let x = r.midX+cos(Double(j)*2.4)*r.width*0.28, y = r.minY+r.height*(0.30+sin(Double(j)*2.4)*0.123)
            let rad = (3+phase*16)*r.width/480
            pen.oval(.init(x:x-rad,y:y-rad*0.36,width:rad*2,height:rad*0.72), .clear,stroke:Ink.ivory.withAlphaComponent(0.76*(1-phase)),width:2.8)
        }
    }
    func drawSteam(_ r: CGRect) {
        guard style.steamStrength > 0 else { return }
        let motion = s.time * 1.9
        for i in 0..<3 {
            let x = r.midX+Double(i-1)*r.width*0.35
            let start = CGPoint(x:x,y:r.maxY+4)
            let sway = sin(motion+Double(i)*1.79)*15
            for j in 0..<2 {
                let dx = Double(j)*13, height = r.height * (j == 0 ? 0.92 : 0.62)
                let path = CGMutablePath()
                path.move(to: CGPoint(x:start.x+dx, y:start.y-Double(j)*39))
                path.addCurve(to: .init(x:x+dx+sway, y:r.maxY-height-Double(j)*40),
                              control1:.init(x:x+dx+42+sway,y:start.y-height*0.35-Double(j)*35),
                              control2:.init(x:x+dx-54+sway,y:start.y-height*0.62-Double(j)*50))
                pen.path(path, Ink.color(0x8BC0DB,(j == 0 ? 0.30:0.17)*style.steamStrength), width:j == 0 ? 6.5:3.2)
            }
            let q = (s.time*0.88+Double(i)*0.37).truncatingRemainder(dividingBy:1)
            pen.oval(.init(x:x+cos(Double(i))*24,y:r.maxY-90*q,width:6,height:9),Ink.gold.withAlphaComponent(1-q))
        }
    }
    func drawFlight(_ motion: ActiveMotion, item: GameObject, image: NSImage?, pose: StageTransform) {
        guard let image else { return }
        let a = motion.action
        let path = Self.trajectory(in:visuals,item:item,action:a,defaultControl:style.flightControl,strength:style.strength)
        let t = motion.t
        let p = Self.flightPoint(t, start:path.0, end:path.2, control:path.1)
        c.saveGState(); defer { c.restoreGState() }
        // 路径在画板坐标内独立求值。图案的翻转和倾角只改变自身，不会把锅心也翻到另一侧。
        c.translateBy(x:p.x+pose.x-item.pose.x, y:p.y+pose.y-item.pose.y)
        c.rotate(by:(pose.rotation+t*a.angle) * .pi/180)
        let size = min(1.18,1.0 + 0.18*sin(t * .pi)) * (1-0.31*t)
        c.scaleBy(x:item.flipX ? -size : size, y:item.flipY ? -size : size)
        pen.image(image,.init(x:-pose.width*item.anchorX, y:-pose.height*item.anchorY,width:pose.width,height:pose.height))
    }
    func sparks(_ m: ActiveMotion, item: GameObject) {
        let i = min(2, m.index ?? 0), origin = visuals.object("ingredient.\(i)")?.pose ?? item.pose
        let t = min(1,(m.t-0.23)/0.77)
        guard style.sparkStrength > 0 && t >= 0 && t < 1 else { return }
        let ink = Ink.accents[i]
        for j in 0..<8 {
            let a = Double(j)*0.39+0.2, k = 0.45+Double((j*7)%5)*0.14
            let x = origin.x + cos(a)*130*t*k, y = origin.rect.maxY - 19 - sin(a)*120*t*k+32*t*t
            pen.oval(.init(x:x,y:y,width:6,height:9), (j%3 == 0 ? Ink.gold : ink).withAlphaComponent(1-t))
        }
        let arc = CGMutablePath()
        arc.move(to:.init(x:origin.x-112,y:origin.y-55))
        arc.addQuadCurve(to:.init(x:origin.x-5,y:origin.y+31),control:.init(x:origin.x-10,y:origin.y-81))
        pen.path(arc,ink.withAlphaComponent((1-t)*0.63),width:4)
    }
    func splash(_ motion: ActiveMotion, center: CGPoint) {
        let t = min(1,max(0,motion.t)), a = motion.action.amount
        let accent = Ink.accents[min(2,motion.index ?? 0)]
        for j in 0..<10 {
            let angle = Double(j) * .pi / 9
            let radius = t*(85+Double(j%3)*19)*a
            let x = center.x+cos(angle)*radius
            let y = center.y-sin(angle)*radius*1.2 + t*t*55
            let d = (1-t)*10
            pen.oval(.init(x:x-d/2,y:y,width:d,height:d*1.4),(j%3 == 0 ? accent : Ink.gold).withAlphaComponent(1-t))
        }
        pen.oval(.init(x:center.x-t*68,y:center.y-t*21,width:t*136,height:t*42),.clear,
                 stroke:Ink.ivory.withAlphaComponent(1-t),width:4)
    }
    func prompts() {
        let message: String
        switch s.phase {
        case .waiting where s.formalStart == nil: message = config.cues.text("拍手开始", "Clap to start")
        case .leadIn: message = config.cues.text("下一小节预备", "Get ready")
        case .preparing: message = config.cues.text("预备   ", "Ready   ") + String(s.countdown ?? config.beatsPerBar)
        case .completed: message = config.cues.text("合奏完成", "Complete")
        case .failed: message = config.cues.text("本轮结束", "Round over")
        case .unstarted: message = config.cues.text("未能开局", "No start")
        default: return
        }
        if s.phase == .waiting {
            let r = CGRect(x:688, y:329,width:680,height:144)
            pen.fill(r,Ink.navy.withAlphaComponent(0.96),radius:22)
            pen.label(message,r,size:77,Ink.ivory,weight:.bold)
        } else {
            pen.fill(.init(x:0,y:0,width:239,height:93),Ink.navy)
            pen.label(message,.init(x:8,y:4,width:220,height:87),size:message.count > 5 ? 30 : 38,Ink.gold)
        }
    }
}
