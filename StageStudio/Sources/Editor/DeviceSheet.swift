import AppKit
import SwiftUI

struct DeviceSnapshot: Equatable {
    struct Screen: Identifiable, Equatable {
        var id: UInt32
        var name: String
        var width: Int
        var height: Int
        var label: String { "\(name)  ·  \(width) × \(height)" }
    }
    var screens: [Screen] = []
    var topology = DisplayTopology(displays: [:], control: nil, verified: false)
    var selection: UInt32?
    var audioName: String?
    var audioWarning: String?
    var audioProfile: AudioDeviceProfile?
    var silent = false
    var assignments = ControllerAssignments()

    static func read(_ model: EditorStore) -> Self {
        let control = NSApp?.keyWindow?.sheetParent ?? NSApp?.mainWindow ?? NSApp?.keyWindow
        let topology = DisplayTopology.read(control: control, preflight: true)
        let screens = NSScreen.screens.compactMap { screen -> Screen? in
            guard let id = screen.studioID else { return nil }
            let mode = CGDisplayCopyDisplayMode(id)
            return Screen(id: id, name: screen.localizedName,
                          width: mode?.pixelWidth ?? Int(screen.frame.width),
                          height: mode?.pixelHeight ?? Int(screen.frame.height))
        }
        let route = AudioDeviceProfile.route(preferredUID: model.preferredAudioUID)
        let audio = route.missingPreferred ? nil : route.output
        return Self(screens: screens, topology: topology, selection: model.displayNumber,
                    audioName: audio?.name, audioWarning: route.warning, audioProfile:audio, silent: model.silent,
                    assignments: model.hub?.assignments ?? ControllerAssignments())
    }

    var route: DisplayRouting.Route { DisplayRouting(topology, selection: selection, rehearsal: false).route }
    var output: Screen? {
        guard case .live(let id) = route else { return nil }
        return screens.first { $0.id == id }
    }
    var screenWarning: String? {
        switch route {
        case .held(let reason): return reason
        case .preview: return L("当前只有操作屏，演出将在本机预览。", "Only the control display is available. The show will preview on this Mac.")
        case .standby, .live: return nil
        }
    }
    var screenLabel: String {
        if let output { return output.name }
        if case .preview = route { return L("本机预览", "Local Preview") }
        return topology.mirrored ? L("镜像已拦截", "Mirroring Blocked") : L("未选定观众屏", "No Audience Display")
    }
    static func playerName(_ index: Int) -> String { ["A", "B", "C"].indices.contains(index) ? ["A", "B", "C"][index] : "\(index + 1)" }
    func keyboardPlayers(_ count: Int) -> String {
        assignments.players.indices.prefix(max(0, count)).filter { assignments.players[$0].keyboard }
            .map(Self.playerName).joined(separator: L("、", ", "))
    }
    func missingPlayers(_ count: Int) -> String {
        assignments.players.indices.prefix(max(0, count)).filter { i in
            let slot = assignments.players[i]
            return !slot.keyboard && !assignments.devices.contains { $0.id == slot.deviceID }
        }.map(Self.playerName).joined(separator: L("、", ", "))
    }
}

struct DeviceSheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var snapshot = DeviceSnapshot()
    @State private var availableOutputs: [AudioDeviceProfile] = []
    @State private var audioTester = AudioOutputTester()
    @State private var testToneError: String?
    @State private var showLatencyWizard = false
    @State private var showContactMonitor = false
    @State private var venueProfiles: [VenueAudioProfile] = []
    @State private var newVenueName = ""
    private var target: DeviceSnapshot {
        var copy = snapshot
        copy.selection = model.displayNumber
        return copy
    }
    private var backup: Binding<UUID?> {
        Binding(get: { model.project.backupAssetID }, set: { id in
            guard id != model.project.backupAssetID else { return }
            model.editDocument(L("设置演出备用画面", "Set Backup Image")) { $0.backupAssetID = id }
        })
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("设备与输出", "Devices & Output")).font(.system(size: 18, weight: .semibold))
                Spacer()
                StudioThemePicker(model: model)
                StudioLanguagePicker(model: model)
                Button {
                    snapshot = DeviceSnapshot.read(model)
                    availableOutputs = AudioDeviceProfile.availableOutputs()
                } label: { Label(L("刷新设备", "Refresh Devices"), systemImage: "arrow.clockwise") }
                    .buttonStyle(StudioButtonStyle(compact: true))
            }.padding(.horizontal, 22).frame(height: 54)
            Line()
            GeometryReader { bounds in
                let compact = bounds.size.height < 495
                ScrollView {
                    deviceColumns(compact: compact)
                        .padding(.vertical, compact ? 8 : 16)
                }
            }
            Line()
            HStack(spacing: 12) {
                Text(L("设备设置在本机生效，备用图片随工程保存。", "Device settings stay on this Mac. The backup image is saved with the show.")).studioText()
                Spacer()
                Button(L("演出前检查…", "Preflight…")) {
                    dismiss()
                    DispatchQueue.main.async { model.refreshPreflight(); model.activeSheet = .check }
                }.buttonStyle(StudioButtonStyle())
                Button(L("完成", "Done")) { dismiss() }.buttonStyle(StudioButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 22).frame(height: 55).background(StudioStyle.panel)
        }.studioSheetSize(width: 832, height: 620)
        .task {
            availableOutputs = AudioDeviceProfile.availableOutputs()
            venueProfiles = VenueProfileStore.load()
            while !Task.isCancelled {
                let latest = DeviceSnapshot.read(model)
                if latest != snapshot { snapshot = latest }
                let outs = AudioDeviceProfile.availableOutputs()
                if outs != availableOutputs { availableOutputs = outs }
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
            }
        }
        .onDisappear {
            audioTester.stop()
            if model.hub?.assignments.claiming != nil { model.hub?.cancelClaim() }
        }
        .sheet(isPresented: $showLatencyWizard) {
            let route = snapshot.audioProfile
            LatencyWizardSheet(model: model, targetProfile: route) { offsetMS in
                guard let route, route.uid != nil else { return }
                model.localCalibration.set(offsetMS, for: route)
                model.saveCalibration?(model.localCalibration)
            }
        }
    }

    private func deviceColumns(compact: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: compact ? 9 : 17) {
                display(compact: compact).id(StudioLanguage.current)
                Line()
                audio(compact: compact)
                Line()
                venuePresets(compact: compact)
                Line()
                backupImage(compact: compact).id(StudioLanguage.current)
            }.padding(.horizontal, 22).frame(width: 407)
            Line(vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Stepper(L("SDL 按键编号  \(model.button)", "SDL Button  \(model.button)"), value: $model.button, in: 0...63)
                        .fixedSize().monospacedDigit()
                        .onChange(of: model.button) { _, value in model.hub?.button = value; model.refreshInputs() }
                    Spacer()
                    Button(L("重新连接手柄", "Reconnect Controllers")) { model.restartControllers() }.buttonStyle(StudioButtonStyle(compact: true))
                        .disabled(model.hub == nil)
                }
                if let hub = model.hub {
                    ContactDebounceControl(hub: hub, expanded: $showContactMonitor)
                }
                ControllerAssignment(model: model).id(StudioLanguage.current)
            }.padding(.horizontal, 22)
        }
    }

    private func display(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 10) {
            SectionHeader(name: L("观众屏", "Audience Display"), icon: "display.2")
            Picker(L("显示器", "Display"), selection: $model.displayNumber) {
                Text(L("自动选择唯一外屏", "Auto-select a single external display")).tag(UInt32?.none)
                ForEach(snapshot.screens) { screen in
                    let home = screen.id == snapshot.topology.control
                    Text(screen.label + (home ? L("（操作屏）", " (control display)") : "")).tag(Optional(screen.id)).disabled(home)
                }
                if let id = model.displayNumber, !snapshot.screens.contains(where: { $0.id == id }) {
                    Text(L("已断开  ·  #\(id)", "Disconnected  ·  #\(id)")).tag(Optional(id))
                }
            }
            if let warning = target.screenWarning {
                Label(warning, systemImage: "exclamationmark.triangle").font(.system(size: 12))
                    .foregroundStyle(StudioStyle.amber).fixedSize(horizontal: false, vertical: true)
            } else if let output = target.output {
                Label(L("扩展桌面  ·  ", "Extended desktop  ·  ") + output.label, systemImage: "display").studioText()
            }
            Picker(L("投送方式", "Scaling"), selection: $model.stretch) {
                Text(L("横向预压缩", "Stretch Correction")).tag(true)
                Text(L("原生等比", "Native 32:10")).tag(false)
            }.pickerStyle(.segmented)
            Text(outputDescription).studioText()
        }
    }

    private var outputDescription: String {
        guard model.stretch else { return L("等比显示 32∶10 舞台，其他宽高比会保留黑边。", "Preserves the 32:10 stage proportions. Other aspect ratios show black bars.") }
        let factor: String
        if let output = target.output, output.height > 0 {
            factor = String(format: L("预计横向系数 %.3f。", "Estimated width factor %.3f."), Double(output.width) / Double(output.height) / 3.2)
        } else { factor = L("16∶9 信号的横向系数为 5/9。", "The width factor for a 16:9 signal is 5/9.") }
        return L("适用于处理器把整帧拉满 32∶10 的场地。", "Use when the display processor stretches the frame to 32:10. ") + factor
    }

    private func audio(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 10) {
            HStack {
                SectionHeader(name: L("声音", "Audio"), icon: model.silent ? "speaker.slash" : "speaker.wave.2")
                Spacer()
                Toggle(L("无声排练", "Silent Rehearsal"), isOn: $model.silent).toggleStyle(.checkbox)
            }
            PropertyRow(L("输出设备", "Output Device")) {
                Picker(L("输出设备", "Output Device"), selection: Binding<String?>(
                    get: { model.preferredAudioUID },
                    set: { uid in
                        model.preferredAudioUID = uid
                        snapshot = DeviceSnapshot.read(model)
                    }
                )) {
                    Text(L("跟随系统默认", "Follow System Default")).tag(String?.none)
                    let uniqueOutputs = availableOutputs.compactMap { dev -> (uid: String, name: String)? in
                        guard let uid = dev.uid, !uid.isEmpty else { return nil }
                        return (uid, dev.name)
                    }
                    ForEach(uniqueOutputs, id: \.uid) { dev in
                        Text(dev.name).tag(Optional(dev.uid))
                    }
                    if let chosen = model.preferredAudioUID, !availableOutputs.contains(where: { $0.uid == chosen }) {
                        Text(L("已断开 · \(chosen)", "Disconnected · \(chosen)")).tag(Optional(chosen))
                    }
                }.labelsHidden().frame(maxWidth: 230)
            }
            if let warning = snapshot.audioWarning {
                Text(warning).font(.system(size: 12)).foregroundStyle(StudioStyle.amber)
            }
            if let route = snapshot.audioProfile, !route.formatDescription.isEmpty {
                Text(route.formatDescription).monospacedDigit().studioText()
            }
            HStack(spacing: 6) {
                Button(L("左声道", "Left")) { playTest(.left) }
                Button(L("右声道", "Right")) { playTest(.right) }
                Button(L("拍掌试音", "Clap Test")) { playTest(.clap) }
                Spacer()
                Button(L("延迟向导…", "Latency Wizard…")) { showLatencyWizard = true }
                    .disabled(snapshot.audioProfile?.uid == nil)
            }.buttonStyle(StudioButtonStyle(compact: true)).disabled(model.silent)
            if let testToneError {
                Text(testToneError).font(.system(size: 11)).foregroundStyle(StudioStyle.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                let route = snapshot.audioProfile
                let value = Binding<Double>(get:{ model.localCalibration.value(for:route) },set:{ amount in
                    model.localCalibration.set(amount,for:route)
                    model.saveCalibration?(model.localCalibration)
                })
                NumericBox(label:L("现场输入补偿", "Input Offset"),value:value,range:LocalInputCalibration.range,suffix:L("毫秒", "ms"),digits:1)
                    .disabled(route?.uid == nil)
                Button(L("归零", "Reset")) { value.wrappedValue = 0 }.buttonStyle(StudioButtonStyle(compact:true))
                    .disabled(value.wrappedValue == 0)
            }
            Text(snapshot.audioProfile?.uid == nil ? L("无法识别声卡，现场补偿为零。请在系统设置中检查输出。", "Audio device unknown. The input offset is zero. Check the output in System Settings.") :
                 L("按本机声卡保存，正值从拍掌时间扣除。延迟向导仅修改本机补偿，不动谱面偏移。", "Saved per audio device. Positive values shift claps earlier. The wizard updates only this local offset.")).studioText()
        }
    }

    private func playTest(_ tone: AudioOutputTester.Tone) {
        testToneError = nil
        do { try audioTester.play(tone, preferredUID: model.preferredAudioUID) }
        catch { testToneError = error.localizedDescription }
    }

    private func venuePresets(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 8) {
            SectionHeader(name: L("场地配置快照", "Venue Profiles"), icon: "building.2")
            HStack(spacing: 6) {
                TextField(L("输入场地名称（如：小剧场主台）", "Venue name (e.g. Main Hall)"), text: $newVenueName)
                    .textFieldStyle(FieldStyle())
                Button(L("保存快照", "Save")) {
                    let profile = VenueProfileStore.capture(name: newVenueName, from: model, audioProfile: snapshot.audioProfile)
                    venueProfiles = VenueProfileStore.upsert(profile)
                    newVenueName = ""
                }.buttonStyle(StudioButtonStyle(compact: true))
            }
            if !venueProfiles.isEmpty {
                VStack(spacing: 4) {
                    ForEach(venueProfiles.prefix(5)) { profile in
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(profile.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text(String(format: L("%@ · %+.1f ms · 去抖 %d ms", "%@ · %+.1f ms · %d ms debounce"),
                                            profile.audioDeviceName ?? L("默认声卡", "Default"),
                                            profile.localOffsetMS, profile.releaseDebounceMS))
                                    .font(.system(size: 10.5)).foregroundStyle(StudioStyle.muted).lineLimit(1)
                            }
                            Spacer()
                            Button(L("套用", "Apply")) {
                                VenueProfileStore.apply(profile, to: model)
                                snapshot = DeviceSnapshot.read(model)
                            }.buttonStyle(StudioButtonStyle(compact: true))
                            Button {
                                venueProfiles = VenueProfileStore.delete(id: profile.id)
                            } label: {
                                Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(StudioStyle.muted)
                            }.buttonStyle(.plain)
                            .help(L("删除此场地快照", "Delete venue profile"))
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            } else {
                Text(L("保存当前声卡、补偿、观众屏、安全框、边缘遮挡、画面压缩、SDL 键号和去抖设置，方便巡演或彩排切换。",
                       "Save audio device, latency offset, audience display, safe frame, edge mask, scaling, controller button and debounce for quick recall."))
                    .studioText()
            }
        }
    }

    private func backupImage(compact: Bool) -> some View {
        let images = model.project.assets.filter { $0.resourceKind == .image }
        let current = model.project.backupAssetID.flatMap(model.assets.image)
        return VStack(alignment: .leading, spacing: compact ? 7 : 9) {
            SectionHeader(name: L("备用画面", "Backup Image"), icon: "rectangle.on.rectangle")
            HStack(spacing: 12) {
                ZStack {
                    Color.black
                    if let current { Image(nsImage: current).resizable().scaledToFit() }
                }.frame(width: 112, height: 35).clipShape(RoundedRectangle(cornerRadius: 4))
                Picker(L("备用图片", "Backup Image"), selection: backup) {
                    Text(L("黑场", "Blackout")).tag(UUID?.none)
                    ForEach(images) { image in Text(image.name).tag(Optional(image.id)) }
                    if let id = backup.wrappedValue, !images.contains(where: { $0.id == id }) {
                        Text(L("无法识别图片", "Unknown Image")).tag(Optional(id))
                    }
                }.labelsHidden()
            }
            Text(backup.wrappedValue != nil && current == nil ? L("图片无法读取，将以黑场备用。", "The backup image cannot be read. The screen will go black instead.") : L("可在素材库导入图片。外屏重连时先显示备用画面。", "Import an image in the Asset Library. The backup appears first when the external display reconnects.")).studioText()
        }
    }
}

private struct ContactDebounceControl: View {
    @ObservedObject var hub: ControllerHub
    @Binding var expanded: Bool
    private static let colors: [Color] = [Color(hex: "#3B82F6"), Color(hex: "#F59E0B"), Color(hex: "#22C55E")]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Stepper(L("松开去抖  \(hub.releaseDebounceMS) ms", "Release Debounce  \(hub.releaseDebounceMS) ms"),
                        value: $hub.releaseDebounceMS, in: ControllerHub.releaseDebounceRange, step: 5)
                    .fixedSize().monospacedDigit()
                Spacer()
                Button(L("清零统计", "Reset Stats")) { hub.resetTelemetry() }
                    .buttonStyle(StudioButtonStyle(compact: true))
            }
            DisclosureGroup(L("5 秒触点方波监视器（A / B / C）", "5s Contact Wave Monitor (A / B / C)"), isExpanded: $expanded) {
                TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                    let now = ProcessInfo.processInfo.systemUptime
                    let windowStart = now - 5.0
                    Canvas { ctx, size in
                        let labelW: CGFloat = 20
                        let plotW = max(1, size.width - labelW - 4)
                        let laneH = size.height / 3.0
                        for player in 0..<3 {
                            let baseY = CGFloat(player) * laneH
                            let highY = baseY + 6
                            let lowY = baseY + laneH - 6
                            let color = Self.colors[player]
                            ctx.draw(Text(["A", "B", "C"][player]).font(.system(size: 10, weight: .semibold)).foregroundStyle(color),
                                     at: CGPoint(x: 9, y: baseY + laneH / 2), anchor: .center)
                            let samples = hub.contactHistory.filter { $0.player == player && $0.time >= windowStart - 1.0 }
                            var path = Path()
                            var currentDown = samples.last(where: { $0.time < windowStart })?.down ?? false
                            var lastX = labelW
                            path.move(to: CGPoint(x: labelW, y: currentDown ? highY : lowY))
                            for sample in samples where sample.time >= windowStart {
                                let x = labelW + CGFloat(max(0, min(1, (sample.time - windowStart) / 5.0))) * plotW
                                if sample.debounced {
                                    ctx.fill(Path(ellipseIn: CGRect(x: x - 3, y: highY - 3, width: 6, height: 6)),
                                             with: .color(StudioStyle.amber))
                                } else {
                                    let prevY = currentDown ? highY : lowY
                                    let nextY = sample.down ? highY : lowY
                                    path.addLine(to: CGPoint(x: x, y: prevY))
                                    path.addLine(to: CGPoint(x: x, y: nextY))
                                    currentDown = sample.down
                                    lastX = x
                                }
                            }
                            if lastX < labelW + plotW {
                                path.addLine(to: CGPoint(x: labelW + plotW, y: currentDown ? highY : lowY))
                            }
                            ctx.stroke(path, with: .color(color), lineWidth: 1.5)
                        }
                    }
                    .frame(height: 84)
                    .background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioStyle.line))
                }
                HStack(spacing: 12) {
                    ForEach(0..<3, id: \.self) { p in
                        let name = DeviceSnapshot.playerName(p)
                        let bounced = hub.debouncedCount[p]
                        let gap = hub.lastReleaseGapMS[p].map { String(format: "%.0f ms", $0) } ?? "—"
                        Text(L("\(name) 间隔 \(gap) · 滤除 \(bounced)", "\(name) gap \(gap) · \(bounced) filtered"))
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(bounced > 0 ? StudioStyle.amber : StudioStyle.faint)
                    }
                }.padding(.top, 4)
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(StudioStyle.muted)
        }
        .padding(8)
        .background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(StudioStyle.line))
    }
}
