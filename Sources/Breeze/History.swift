import SwiftUI
import BreezeCore

struct Frame {
    let time: Date
    let levels: [Component: Double]
    let speeds: [Double?]
    init(_ sample: Snapshot) {
        time = sample.time
        levels = sample.temperatures
        speeds = sample.fans.map(\.actual)
    }
    func speed(_ i: Int) -> Double? { speeds.indices.contains(i) ? speeds[i] : nil }
}

extension Component {
    var tint: Color {
        switch self {
        case .cpu: return .blue
        case .gpu: return .orange
        case .ssd: return Color(nsColor: .systemMint)
        case .battery: return .purple
        case .other: return .secondary
        }
    }
}

func elapsed(_ seconds: Double) -> String {
    let s = max(0, Int(seconds.rounded()))
    return String(format: "%d:%02d", s/60, s%60)
}

struct History: View {
    let frames: [Frame]
    let minutes: Int
    let units: Degrees
    @State private var hover: Double?
    var graph: Graph?
    var probe: Component?
    var curve: Curve?


    var body: some View {
        let end = frames.last?.time ?? Date()
        let length = Double(minutes * 60)
        let start = end.addingTimeInterval(-length)
        let scale = axis()
        let focus = hover.flatMap { fraction -> Frame? in
            let t = start.addingTimeInterval(fraction * length)
            guard let first = frames.first, t >= first.time.addingTimeInterval(-1) else { return nil }
            return frames.min { abs($0.time.timeIntervalSince(t)) < abs($1.time.timeIntervalSince(t)) }
        }
        Canvas { ctx, size in
            let w = size.width-40, h = size.height-29
            func x(_ t: Date) -> Double { 34 + w*t.timeIntervalSince(start)/length }
            func y(_ v: Double) -> Double { 8 + h*(scale.max-v)/(scale.max-scale.min) }
            func line(_ p: CGPoint, _ q: CGPoint, _ tint: Color, _ dash: [CGFloat] = [], _ width: Double = 1) {
                var path = Path()
                path.move(to: p); path.addLine(to: q)
                ctx.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dash))
            }
            for tick in scale.ticks {
                let py = y(tick)
                let full = curve.map { Double($0.full) == tick } ?? false
                let low = curve.map { Double($0.start) == tick } ?? false
                let color: Color = full ? .red : low ? Color.primary.opacity(0.62) : .secondary.opacity(0.2)
                line(CGPoint(x:34,y:py), CGPoint(x:w+34,y:py), color, full ? [5,4] : low ? [1,4] : [], full || low ? 1.6 : 1)
                let label = graph == nil ? "\(units.whole(Int(tick)))°" : tick == 0 ? "0" : "\(Int(tick/1000))k"
                ctx.draw(Text(label).font(.system(size:11)).foregroundColor(full ? .red : .secondary), at: CGPoint(x:28,y:py), anchor:.trailing)
            }
            for i in 0...4 {
                let label = i == 4 ? "Now" : "−" + elapsed(length * Double(4-i)/4)
                ctx.draw(Text(label).font(.system(size:11)).foregroundColor(.secondary), at: CGPoint(x:34+w*Double(i)/4,y:size.height-7), anchor: i == 0 ? .leading : i == 4 ? .trailing : .center)
            }
            let current = focus ?? frames.last
            if let frame = current {
                let px = x(frame.time)
                line(CGPoint(x:px,y:5),CGPoint(x:px,y:h+10),.secondary.opacity(0.65),[2,3])
            }
            func trace(_ tint: Color, dashed: Bool = false, read: (Frame)->Double?) {
                var path = Path(), gap = true
                for f in frames {
                    guard let value = read(f) else { gap = true; continue }
                    let pt = CGPoint(x:x(f.time),y:y(value))
                    if gap { path.move(to:pt) } else { path.addLine(to:pt) }
                    gap = false
                }
                ctx.stroke(path,with:.color(tint),style:StrokeStyle(lineWidth:1.8,lineCap:.round,lineJoin:.round,dash:dashed ? [5,3] : []))
                if let f = current, let v = read(f) {
                    let circle = Path(ellipseIn:CGRect(x:x(f.time)-4,y:y(v)-4,width:8,height:8))
                    ctx.fill(circle, with:.color(tint))
                    ctx.stroke(circle,with:.color(Color(nsColor:.windowBackgroundColor)),lineWidth:1)
                }
            }
            if let graph {
                if graph != .second { trace(.blue) { $0.speed(0) } }
                if graph != .first { trace(.orange, dashed:true) { $0.speed(1) } }
            } else {
                for c in Component.controlled where probe == nil || c == probe {
                    trace(c.tint) { $0.levels[c] }
                }
            }
        }
        .contentShape(Rectangle())
        .overlay {
            GeometryReader { geo in
                let w = max(1, geo.size.width - 40)
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    switch phase {
                    case .active(let point): hover = min(1, max(0, (point.x - 34) / w))
                    case .ended: hover = nil
                    }
                }
                if let f = focus {
                    let right = (hover ?? 0) < 0.5
                    let x = 34 + (hover ?? 0) * w
                    VStack(alignment: .leading, spacing: 2) {
                        Text("−" + elapsed(end.timeIntervalSince(f.time))).foregroundStyle(.secondary)
                        if let graph {
                            ForEach(0..<2, id: \.self) { i in
                                if graph != (i == 0 ? .second : .first), let value = f.speed(i) {
                                    Text("Fan \(i + 1)  \(Int(value.rounded())) RPM")
                                }
                            }
                        } else {
                            ForEach(Component.controlled) { c in
                                if (probe == nil || probe == c), let value = f.levels[c] {
                                    Text(c.rawValue + String(format: "  %.1f", units.display(value)) + units.rawValue)
                                }
                            }
                        }
                    }.font(.system(size: 10, weight: .medium)).padding(6)
                    .background(Color(nsColor:.windowBackgroundColor).opacity(0.97), in: RoundedRectangle(cornerRadius: 7))
                    .offset(x: right ? x + 8 : x - 123, y: 2).allowsHitTesting(false)
                }
            }
        }
        .accessibilityLabel(graph != nil ? "Fan RPM history" : "Temperature history in \(units.rawValue)")
    }

    private func axis() -> (min:Double,max:Double,ticks:[Double]) {
        if graph != nil { return (0,10000,[0,5000,10000]) }
        if let curve, let probe {
            let a = Double(curve.start), b = Double(curve.full)
            var low = a, high = b
            for frame in frames {
                guard let value = frame.levels[probe] else { continue }
                low = min(low, value)
                high = max(high, value)
            }
            let lo = floor(low/5)*5-5
            let hi = ceil(high/5)*5+5
            let gap = (hi-lo) * 0.15
            return (lo,hi,[lo,a,b,hi].filter { ($0 != lo || a-lo >= gap) && ($0 != hi || hi-b >= gap) })
        }
        var lo = 30.0, hi = 105.0
        for frame in frames {
            for value in frame.levels.values {
                if value < lo { lo = floor(value/10)*10 }
                if value > hi { hi = ceil(value/10)*10 }
            }
        }
        return (lo,hi,Array(stride(from:lo,through:hi,by:20)))
    }
}
