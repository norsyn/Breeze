import SwiftUI
import BreezeCore

private func rpm(_ n: Double?) -> String { n.map { Int($0.rounded()).formatted() } ?? "—" }
private func color(_ i: Int) -> Color { i == 0 ? .blue : .orange }

private struct Dial: View {
    let fan: Fan
    let measured: Double?
    let blasting: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = false
    @State private var showingMinimum = false
    private var miniRange: ClosedRange<Double>? {
        guard Hardware.current == .mini, fan.id == 0,
              fan.limits == Hardware.mini.limits.first else { return nil }
        return fan.limits
    }
    var body: some View {
        let top = fan.limits?.upperBound
        let fraction = min(1, (measured ?? 0) / (top ?? 1))
        VStack(spacing: 0) {
            ZStack {
                let stroke = StrokeStyle(lineWidth: 9, lineCap: .round)
                ZStack {
                    Circle().trim(from: 0, to: 230/360).stroke(.secondary.opacity(0.18), style: stroke)
                    if top != nil && fraction > 0 {
                        Circle().trim(from: 0, to: 230/360 * fraction)
                            .stroke(color(fan.id), style: stroke)
                            .shadow(color: color(fan.id).opacity(glow ? 0.55 : 0), radius: glow ? 6 : 0)
                    }
                    if let range = miniRange {
                        Capsule().fill(.primary)
                            .frame(width: 17, height: 2.5)
                            .offset(x: 57)
                            .rotationEffect(.degrees(230 * range.lowerBound / range.upperBound))
                            .accessibilityHidden(true)
                    }
                }.frame(width: 114, height: 114).rotationEffect(.degrees(155)).offset(y: 16)
                .onChange(of: blasting && !reduceMotion, initial: true) { _, pulse in
                    withAnimation(pulse ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : nil) {
                        glow = pulse
                    }
                }
                VStack(spacing: 1) {
                    Text(Hardware.current == .mini ? "Mac mini" : "Fan \(fan.id+1)").font(.callout.weight(.medium)).foregroundStyle(color(fan.id))
                    Text(rpm(measured)).monospacedDigit().font(.system(size: 24, weight: .semibold, design: .rounded))
                    Text("RPM").font(.caption2).foregroundStyle(.secondary)
                }.offset(y: 14)
            }.frame(maxWidth: .infinity).frame(height: 98)
            if let range = miniRange {
                Button {
                    showingMinimum.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text("Min \(rpm(range.lowerBound)) · Max \(rpm(top)) RPM")
                        Image(systemName: "info.circle").foregroundStyle(.blue)
                    }.font(.caption)
                }
                .buttonStyle(.plain)
                .help("Why does the fan keep spinning at idle?")
                .popover(isPresented: $showingMinimum) {
                    MinimumInfo(minimum: range.lowerBound)
                }
            } else {
                Text("Max \(rpm(top))").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct MinimumInfo: View {
    let minimum: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Why is the fan still spinning?").font(.headline)
            Text("The mark shows the minimum fan speed. While awake, this Mac mini normally idles around \(rpm(minimum)) RPM.")
            Text("Start sets when Adaptive adds cooling. Below that threshold, macOS controls the fan after cooldown.")
        }.frame(width: 240).fixedSize(horizontal: false, vertical: true).padding(14)
    }
}

struct Panel: View {
    @ObservedObject var model: Model
    @ObservedObject var control: Controller
    @State var tab = "Overview"
    @State var settingsOpen = false
    @State var selected = Component.cpu
    @State var solo: Component?
    @State private var group = Component.cpu
    @State private var query = ""
    private var fans: [Fan] { model.sample?.fans ?? [] }
    private var sensors: [Sensor] { model.sample?.sensors ?? [] }
    private var auto: Bool { Hardware.current?.matches(fans, owned: false) == true }

    private var frame: Frame? { model.latest }
    private var peak: Component? { model.peak?.group }
    private func temperature(_ n: Double?) -> String {
        n.map { model.units.reading($0, decimals: model.decimals) + "°" } ?? "—"
    }
    private func thresholds(_ component: Component) -> Curve {
        model.settings.curves[component] ?? component.suggestion
    }

    private func reading(_ component: Component) -> some View {
        return reading(component, value: frame?.levels[component])
    }

    private func reading(_ component: Component, value: Double?) -> some View {
        let color: Color
        let status: String
        switch thresholds(component).level(at: value) {
        case .full: (color, status) = (.red, "At or above Full")
        case .cooling: (color, status) = (.orange, "At or above Start")
        case .below: (color, status) = (.primary, "Below Start")
        case nil: (color, status) = (.secondary, "No reading")
        }
        return Text(temperature(value)).foregroundStyle(color)
            .accessibilityValue(status).help(status)
    }

    private var blast: Bool { control.active && control.mode == .full }
    private let supported = Hardware.current != nil
    private let components = Hardware.current?.components ?? Component.controlled

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "wind").foregroundStyle(.blue).font(.title2)
                Text("Breeze").font(.title3.bold())
                Spacer()
                Text(peak?.rawValue ?? "Peak").foregroundStyle(.secondary)
                reading(peak ?? .cpu).font(.title3.weight(.semibold))
                Button {
                    settingsOpen.toggle()
                } label: { Image(systemName:"gearshape").font(.title2).foregroundStyle(.secondary) }
                .buttonStyle(.plain).accessibilityLabel("Settings").help("Settings")
            }
            HStack {
                ForEach([Mode.system, .curves, .full], id: \.self) { mode in
                    Button {
                        control.select(mode)
                    } label: {
                        Label(mode == .curves ? "Adaptive" : mode == .full ? "Full Blast" : mode.rawValue,
                              systemImage: mode == .system ? "apple.logo" : mode == .curves ? "chart.xyaxis.line" : "fan.fill")
                            .frame(maxWidth: .infinity).padding(.vertical, 7).contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .background(control.mode == mode ? Color.blue : Color.secondary.opacity(0.12), in: Capsule())
                    .foregroundStyle(control.mode == mode ? Color.white : Color.primary)
                    .disabled(mode != .system && (!supported || control.configuring || control.busy || control.mode == .test || (!control.active && !auto)))
                }
            }
            let state = !supported ? "Monitoring only · unsupported hardware" :
                (control.mode == .system && !auto && model.sample != nil && !control.busy ? "Automatic mode unconfirmed · check other fan apps or restart" :
                (control.status.isEmpty ? "macOS manages cooling · Full Blast lasts 60s" : control.status))
            HStack(spacing: 10) {
                if control.mode == .curves, control.active, !control.busy, let phase = control.phase {
                    let tint: Color = phase == .waiting ? .orange : phase == .idle ? .secondary : phase == .cooldown ? .teal : .blue
                    HStack(spacing: 5) {
                        Image(systemName: phase == .waiting ? "clock" : phase == .idle ? "apple.logo" : phase == .cooldown ? "arrow.down.right" : "fan.fill")
                        Text(phase.rawValue).fontWeight(.semibold)
                    }
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(tint.opacity(0.12), in: Capsule())
                    .accessibilityElement(children: .ignore).accessibilityLabel(phase.rawValue)
                }
                Text(state).foregroundStyle(.secondary).lineLimit(2).help(state)
                if blast || control.mode == .test {
                    Button("Cancel") { control.choose(.system) }.buttonStyle(.link)
                }
            }.font(.callout).frame(maxWidth: .infinity)
            Divider()
            if settingsOpen {
                preferences
            } else {
                HStack(spacing: 2) {
                    ForEach(["Overview","Cooling","Sensors"], id: \.self) { page in
                        Button { tab = page } label: {
                            Text(page).frame(maxWidth: .infinity).padding(.vertical, 3).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(tab == page ? .isSelected : [])
                        .background(tab == page ? Color.secondary.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                }.padding(2).background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                Group {
                    if let error = model.error { Text("Retrying… \(error)") }
                    else if model.sample == nil { ProgressView("Reading sensors…") }
                    else if tab == "Overview" { overview }
                    else if tab == "Cooling" { cooling }
                    else { sensorList }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .monospacedDigit().padding(16)
        .frame(width:425,height: min(620, (NSScreen.main?.visibleFrame.height ?? 730) - 30))
        .onChange(of: tab == "Sensors" && !settingsOpen, initial: true) { _, detailed in
            model.detailed = detailed
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ViewBuilder private func playback<Content: View>(
        @ViewBuilder content: @escaping ([Frame]) -> Content
    ) -> some View {
        if reduceMotion {
            content(model.history)
        } else {
            let samples = model.playbackHistory
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: samples.count < 2)) { tick in
                content(Frame.playback(samples, at: tick.date))
            }
        }
    }

    private var overview: some View {
        playback { history in overview(history) }
    }

    private func overview(_ history: [Frame]) -> some View {
        let current = history.last
        return VStack(spacing: 7) {
            HStack { ForEach(fans) { Dial(fan:$0, measured:current?.speed($0.id), blasting: blast) } }
            HStack(spacing:14) {
                Text("Fan speed").font(.headline)
                Spacer()
                ForEach(0..<(fans.count == 2 ? 2 : 0),id:\.self) { i in
                    let visible = model.graph == .both || model.graph == (i == 0 ? .first : .second)
                    Button {
                        model.graph = model.graph == .both ? (i == 0 ? .second : .first) : .both
                    } label: {
                        Text(i == 0 ? "━  Fan 1" : "╌  Fan 2").strikethrough(!visible)
                            .foregroundStyle(visible ? color(i) : .secondary).fontWeight(.medium)
                    }.buttonStyle(.plain).accessibilityValue(visible ? "Shown" : "Hidden")
                }
            }
            History(frames:history,minutes:model.minutes,units:model.units,decimals:model.decimals,graph: fans.count == 1 ? .first : model.graph)
            HStack(spacing:3) {
                ForEach(components) { c in
                    Button {
                        selected = c
                        solo = solo == c ? nil : c
                    } label: {
                        VStack(spacing:2) {
                            dotLabel(c)
                            reading(c, value: current?.levels[c]).monospacedDigit().font(.title3.weight(.semibold))
                        }.frame(maxWidth:.infinity).padding(.vertical,5)
                            .background(solo == c ? Color(nsColor:.controlBackgroundColor) : .clear,in:RoundedRectangle(cornerRadius:8))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(solo == c ? "Show all temperatures" : "Show only \(c.rawValue)")
                }
            }.padding(4).background(.secondary.opacity(0.13),in:RoundedRectangle(cornerRadius:12))
            History(frames:history,minutes:model.minutes,units:model.units,decimals:model.decimals,probe:solo,curve:solo.map(thresholds))
        }
    }

    private func dotLabel(_ c: Component) -> some View {
        HStack(spacing:5) {
            Circle().fill(c.tint).frame(width:7,height:7)
            Text(c.rawValue).font(.callout.weight(.medium))
        }
    }

    private func probeButton(_ c: Component) -> some View {
        Button {
            selected = c
            tab = "Cooling"
        } label: {
            dotLabel(c).frame(width:78,alignment:.leading).padding(6)
                .background(tab == "Cooling" && selected == c ? Color.secondary.opacity(0.2) : .clear,in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var cooling: some View {
        let curve = thresholds(selected)
        return VStack(spacing:11) {
            Grid(horizontalSpacing:22, verticalSpacing:4) {
                GridRow {
                    Text("Probe")
                    Text("Now")
                    Text("Start \(model.units.rawValue)")
                    Text("Full \(model.units.rawValue)")
                }.font(.callout).foregroundStyle(.secondary)
                ForEach(components) { c in
                    GridRow {
                        probeButton(c)
                        reading(c).fontWeight(.medium)
                        field(c, \.start, c.startRange)
                        field(c, \.full, c.fullRange)
                    }
                }
            }.controlSize(.small)
            Divider()
            HStack {
                Text("\(selected == .ssd ? "SSD NAND" : selected.rawValue) history").font(.headline)
                Spacer()
                Button("Reset thresholds") { model.settings.curves[selected] = selected.suggestion }
                    .buttonStyle(.link).font(.callout).help("Restore \(selected.rawValue) suggestions")
            }
            playback { history in
                History(frames:history,minutes:model.minutes,units:model.units,decimals:model.decimals,probe:selected,curve:curve)
            }
                .frame(maxHeight:180)
            HStack {
                HStack(spacing: 4) {
                    Text("● Now").foregroundStyle(selected.tint)
                    reading(selected)
                }
                Spacer()
                Text("··· Start \(model.units.whole(curve.start))°").foregroundStyle(.secondary)
                Spacer()
                Text("– – Full \(model.units.whole(curve.full))°").foregroundStyle(.red)
            }.font(.callout.weight(.semibold))
            if control.mode == .curves { Text("Threshold changes apply live").font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func field(_ c: Component, _ key: WritableKeyPath<Curve,Int>, _ range: ClosedRange<Int>) -> some View {
        let value = Binding<Int>(get: { (model.settings.curves[c] ?? c.suggestion)[keyPath:key] },
                                 set: { selected = c; model.settings.curves[c, default:c.suggestion][keyPath:key] = $0 })
        let title = c.rawValue + (key == \.start ? " start" : " full")
        return HStack(spacing:3) {
            TextField(title, value: Binding(get: {model.units.whole(value.wrappedValue)}, set: { newValue in
                let celsius = model.units.stored(newValue)
                if range.contains(celsius) { value.wrappedValue = celsius }
            }), format:.number.grouping(.never))
            .labelsHidden().multilineTextAlignment(.center).frame(width:38)
            Stepper(title,value:value,in:range).labelsHidden()
        }.help("Enter \(model.units.whole(range.lowerBound))–\(model.units.whole(range.upperBound))\(model.units.rawValue) · 1°C steps")
    }

    private func slider(_ label: String, _ value: Binding<Int>, _ range: ClosedRange<Double>) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(label).fontWeight(.medium)
                Spacer()
                Text("\(value.wrappedValue) s").foregroundStyle(Color.accentColor).fontWeight(.semibold)
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Int($0.rounded()) }), in:range).accessibilityLabel(label)
        }.controlSize(.small)
    }

    private var preferences: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("Settings").font(.title3.bold())
                Spacer()
                Button("Done") { settingsOpen = false }.buttonStyle(.link)
            }
            HStack {
                Picker("Menu bar", selection: $model.display) {
                    ForEach(Display.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Spacer()
                Label(model.title, systemImage: "wind").padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.secondary.opacity(0.14), in: Capsule())
            }
            HStack {
                Picker("Units", selection: $model.units) {
                    ForEach(Degrees.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Spacer()
                Picker("History", selection: $model.minutes) {
                    ForEach([1,5,10], id: \.self) { Text("\($0) min").tag($0) }
                }
            }.pickerStyle(.segmented).controlSize(.small)
            Toggle("Show one decimal place for temperatures", isOn: $model.decimals)
            Toggle(model.units == .celsius ? "Highlight temperature within 3°C of Full" : "Highlight temperature within 5.4°F of Full", isOn: $model.warn)
                .disabled(model.display == .speed)
            Toggle("Launch at login", isOn: Binding(get: { model.login }, set: model.setLogin))
            if supported {
                Toggle("Remember System or Adaptive on launch", isOn: $model.rememberMode)
                    .help("Only System or Adaptive can resume. Full Blast and tests never resume.")
                Toggle("Allow automatic fan control", isOn: Binding(get: { control.automaticAccess }, set: control.setAutomaticAccess))
                    .disabled(control.busy || control.active || control.configuring)
                    .help("Install or remove a local helper for this account and Breeze build. End any active session first.")
            }
            if !model.loginMessage.isEmpty { Text(model.loginMessage).font(.caption).lineLimit(2) }
            Divider()
            HStack {
                Text("Fan response").font(.headline)
                Spacer()
                Button("Reset timing") {
                    var settings = model.settings
                    let defaults = Settings()
                    settings.rise = defaults.rise
                    settings.hold = defaults.hold
                    settings.fall = defaults.fall
                    model.settings = settings
                }.buttonStyle(.link)
            }
            VStack(spacing:8) {
                slider("Ramp Up", $model.settings.rise, 1...5)
                slider("Hold", $model.settings.hold, 0...30)
                slider("Ramp Down", $model.settings.fall, 1...90)
                Text("Hold delays the slowdown after temperatures fall.").font(.callout).foregroundStyle(.secondary)
            }.padding(12).background(.secondary.opacity(0.12),in:RoundedRectangle(cornerRadius:12))
            if control.active && control.mode == .system {
                Button("End authorized session") { control.stop() }.buttonStyle(.link)
            } else {
                Text(control.automaticAccess ? "Automatic access is limited to this build and account." : "Approval expires on quit, sleep or a control error.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Divider()
            HStack {
                Button("Test · 15s") { control.choose(.test) }
                    .disabled(!supported || control.configuring || control.mode != .system || !auto || control.busy)
                    .help("Test fan speed up to full blast, then return to macOS")
                Spacer()
                Button("Quit Breeze") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
        }
    }

    private var sensorList: some View {
        let current = frame
        let history = model.history
        return VStack(spacing:8) {
            Grid(horizontalSpacing:22,verticalSpacing:1) {
                GridRow {
                    Text("Probe")
                    Text("Low")
                    Text("Now")
                    Text("Peak")
                }.font(.callout).foregroundStyle(.secondary)
                ForEach(components) { c in
                    let series = history.compactMap { $0.levels[c] }
                    GridRow {
                        probeButton(c)
                        Text(temperature(series.min()))
                        Text(temperature(current?.levels[c])).fontWeight(.semibold)
                        Text(temperature(series.max()))
                    }
                }
            }
            Divider()
            HStack {
                Text("Live sensors").font(.headline)
                Spacer()
                Text("\(sensors.count) probes").foregroundStyle(.secondary)
            }
            Picker("Sensor group", selection: $group) {
                ForEach(components + [.other]) { g in Text(g.rawValue).tag(g) }
            }.pickerStyle(.segmented).labelsHidden()
            TextField("Filter by name or key", text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack {
                    ForEach(sensors.filter { $0.group == group && (query.isEmpty || ($0.id + " " + $0.label).localizedCaseInsensitiveContains(query)) }) { sensor in
                        HStack {
                            Text(sensor.id).font(.system(.body,design:.monospaced)).foregroundStyle(.secondary)
                            Text(sensor.label)
                            Spacer()
                            Text(temperature(sensor.value))
                        }.padding(.horizontal,4).padding(.vertical,3)
                    }
                }
            }.id(group)
            Text("Estimated names · Other probes never drive the fans.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
