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
        let audio = AudioDeviceProfile.read()
        return Self(screens: screens, topology: topology, selection: model.displayNumber,
                    audioName: audio?.name, audioProfile:audio, silent: model.silent,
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
                Button { snapshot = DeviceSnapshot.read(model) } label: { Label(L("刷新设备", "Refresh Devices"), systemImage: "arrow.clockwise") }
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
            while !Task.isCancelled {
                let latest = DeviceSnapshot.read(model)
                if latest != snapshot { snapshot = latest }
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
            }
        }
        .onDisappear { if model.hub?.assignments.claiming != nil { model.hub?.cancelClaim() } }
    }

    private func deviceColumns(compact: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: compact ? 9 : 17) {
                display(compact: compact).id(StudioLanguage.current)
                Line()
                audio(compact: compact)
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
            PropertyRow(L("系统默认输出", "System Output")) {
                Text(snapshot.audioName ?? L("无法识别", "Unknown")).lineLimit(1).truncationMode(.middle).help(snapshot.audioName ?? L("请检查系统声音设置", "Check Sound in System Settings"))
            }
            if let route = snapshot.audioProfile, !route.formatDescription.isEmpty {
                Text(route.formatDescription).monospacedDigit().studioText()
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
                 L("按本机声卡保存，正值从拍掌时间扣除。请按实测填写，切换输出请用系统声音设置。", "Enter the measured offset for this audio device. Positive values shift claps earlier. Change the output in System Settings.")).studioText()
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
