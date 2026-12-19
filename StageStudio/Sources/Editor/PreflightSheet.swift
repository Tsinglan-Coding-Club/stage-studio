import SwiftUI

struct PreflightSheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var onlyErrors = false
    @State private var devices: DeviceSnapshot?

    private func countText(_ count: Int, _ noun: String) -> String {
        "\(count) \(noun)\(count == 1 ? "" : "s")"
    }

    var body: some View {
        let report = model.preflight
        let current = devices ?? report.devices
        let issues = report.documentIssues + report.deviceIssues(current)
        let blocking = issues.filter(\.blocking)
        let errors = blocking.count
        let visible = onlyErrors && errors > 0 ? blocking : issues
        return VStack(spacing: 0) {
            HStack(spacing: 16) {
                Text(L("演出前检查", "Preflight")).font(.system(size: 18, weight: .semibold))
                Text(L("\(model.project.acts.count) 幕    \(model.project.pages.count) 页    \(report.mediaCount) 份素材", "\(countText(model.project.acts.count, "act"))    \(countText(model.project.pages.count, "slide"))    \(countText(report.mediaCount, "asset"))"))
                    .font(.system(size: 12.5)).foregroundStyle(StudioStyle.muted)
                Spacer()
                Button {
                    model.refreshPreflight()
                    devices = model.preflight.devices
                } label: { Label(L("重新检查", "Check Again"), systemImage: "arrow.clockwise") }
                    .buttonStyle(StudioButtonStyle(compact: true))
            }.padding(.horizontal, 22).frame(height: 56)
            Line()
            HStack(spacing: 18) {
                if report.checked {
                    Label(L("\(errors) 项错误", countText(errors, "error")), systemImage: "xmark.octagon.fill").foregroundStyle(errors > 0 ? StudioStyle.danger : StudioStyle.muted)
                    Label(L("\(issues.count - errors) 项提醒", countText(issues.count - errors, "warning")), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(issues.count > errors ? StudioStyle.amber : StudioStyle.muted)
                } else { Text(L("等待检查", "Waiting to check")) }
                Spacer()
                if errors > 0 {
                    Toggle(L("只看错误", "Errors Only"), isOn: $onlyErrors).toggleStyle(.checkbox).font(.system(size: 12))
                } else if report.checked {
                    Text(L("提醒不影响启动演出", "Warnings do not block the show.")).studioText()
                }
            }.font(.system(size: 13, weight: .semibold)).padding(.horizontal, 22).frame(height: 40).background(StudioStyle.panel)
            Line()
            if issues.isEmpty {
                VStack(spacing: 9) {
                    if report.checked {
                        Image(systemName: "checkmark.circle").font(.system(size: 28)).foregroundStyle(StudioStyle.accent)
                        Text(L("未发现需要处理的项目", "No issues found")).font(.headline)
                        Text(L("已核对工程与设备信息。请在现场检查读谱效果、返听和投屏。", "Show and devices checked. Verify score legibility, monitoring and projection at the venue.")).studioText()
                    } else { ProgressView().controlSize(.small) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(visible, id: \.self) { issue in
                            PreflightRow(issue: issue, location: issue.pageID.flatMap { report.locations[$0] }, applyFix: { fix in
                                if case .expandDenseStaff = fix {
                                    dismiss()
                                    DispatchQueue.main.async { model.applyPreflightFix(fix) }
                                } else {
                                    model.applyPreflightFix(fix)
                                    model.refreshPreflight()
                                    devices = model.preflight.devices
                                }
                            }) {
                                navigate(issue)
                            }
                            Line()
                        }
                    }.padding(.horizontal, 22)
                }
            }
            Line()
            HStack(spacing: 18) {
                summary("display", current.screenLabel)
                summary(current.silent ? "speaker.slash" : "speaker.wave.2", current.silent ? L("无声排练", "Silent Rehearsal") : current.audioWarning ?? current.audioName ?? L("未知音频输出", "Unknown Output"))
                let count = current.assignments.players.filter { !$0.keyboard && $0.deviceID != nil }.count
                summary("gamecontroller", L("\(count) 只手柄已启用", "\(countText(count, "controller")) active"))
                Button(L("设备与输出…", "Devices & Output…")) { navigate(.init(pageID: nil, message: "", target: .devices)) }
                    .buttonStyle(.link).fixedSize()
            }.padding(.horizontal, 22).frame(height: 43).background(StudioStyle.panel)
            Line()
            HStack(spacing: 12) {
                if errors > 0 {
                    Text(L("修复错误后，重新检查再演出。", "Fix the errors and check again before presenting.")).font(.system(size: 12)).foregroundStyle(StudioStyle.danger)
                } else {
                    Text(L("请在现场核对按键、实际返听、投屏比例与延迟。", "Check keys, monitor audio, display scaling and latency at the venue.")).studioText()
                }
                Spacer()
                Button(L("关闭", "Close")) { dismiss() }.buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
                Button(L("从头演出", "Present from Start")) {
                    dismiss()
                    DispatchQueue.main.async { model.startPlayback(.show, fromFirst: true) }
                }.buttonStyle(StudioButtonStyle(primary: true)).disabled(!report.checked || errors > 0)
            }.padding(.horizontal, 22).frame(height: 58)
        }.studioSheetSize(width: 748, height: 510)
        .task {
            if !model.preflight.checked { model.refreshPreflight() }
            while !Task.isCancelled {
                let latest = DeviceSnapshot.read(model)
                if latest != devices { devices = latest }
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
            }
        }
    }

    private func summary(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(.system(size: 12.5)).foregroundStyle(StudioStyle.muted)
            .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading).help(text)
    }

    private func navigate(_ issue: PreflightIssue) {
        dismiss()
        DispatchQueue.main.async {
            if let id = issue.pageID {
                model.showPageBrowser = false
                model.selectPage(id)
                model.showNavigator = true
                model.showInspector = true
            }
            switch issue.target {
            case .page: break
            case .settlement: model.activeSheet = .settlement
            case .devices: model.activeSheet = .preferences
            case .resources: model.openResources()
            }
        }
    }
}

private struct PreflightRow: View {
    let issue: PreflightIssue
    let location: String?
    let applyFix: (PreflightIssue.QuickFix) -> Void
    let navigate: () -> Void
    @State private var hovered = false
    private var action: String {
        switch issue.target {
        case .devices: return L("设备与输出", "Devices & Output")
        case .page: return L("定位页面", "Go to Slide")
        case .settlement: return L("设置结算", "Edit Outcome")
        case .resources: return L("素材库", "Asset Library")
        }
    }
    private func fixTitle(_ fix: PreflightIssue.QuickFix) -> String {
        switch fix {
        case .disableSilentRehearsal: return L("开启声音", "Enable Audio")
        case .assignKeyboard(let idx):
            let name = DeviceSnapshot.playerName(idx)
            return L("玩家 \(name) 改用键盘", "Keyboard for \(name)")
        case .shortenTransition(_, let sec):
            return String(format: L("缩短至 %.2fs", "Shorten to %.2fs"), sec)
        case .cutTransition: return L("改为直接切换", "Use Cut")
        case .expandDenseStaff: return L("打开谱面检查", "Inspect Score")
        case .restoreMixVolume: return L("恢复音量", "Restore Volume")
        }
    }
    var body: some View {
        HStack(spacing: 10) {
            Button(action: navigate) {
                HStack(spacing: 12) {
                    Image(systemName: issue.blocking ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(issue.blocking ? StudioStyle.danger : StudioStyle.amber)
                        .font(.system(size: 15)).frame(width: 19).accessibilityLabel(issue.blocking ? L("错误", "Error") : L("提醒", "Warning"))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(location ?? (issue.target == .devices ? L("本机设备", "Local Devices") : L("演出工程", "Show")))
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(StudioStyle.muted).lineLimit(1).truncationMode(.middle)
                        Text(issue.message).font(.system(size: 13)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 6)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let fix = issue.quickFix {
                Button(fixTitle(fix)) { applyFix(fix) }
                    .buttonStyle(StudioButtonStyle(compact: true))
                    .fixedSize()
            }
            Button(action: navigate) {
                HStack(spacing: 4) {
                    Text(action).font(.system(size: 12, weight: .medium)).foregroundStyle(StudioStyle.accent).fixedSize()
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(StudioStyle.faint)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
        }.padding(.vertical, 11).padding(.horizontal, 6)
            .background(hovered ? StudioStyle.accent.opacity(0.055) : .clear)
            .onHover { hovered = $0 }
    }
}
