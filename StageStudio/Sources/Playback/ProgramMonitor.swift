import AppKit
import Combine
import QuartzCore
import SwiftUI

/// 表示软件合成的内容。没有采集外接设备，不把已提交的纹理宣称为投影反馈。
enum ProgramKind: String, Equatable {
    case slide, transition, blackout, backup, blackBackup, freeze, score, picture, resultBlack
    var title: String {
        switch self {
        case .slide: return L("本页实况", "Current slide")
        case .transition: return L("转场中", "Transition")
        case .blackout: return L("紧急遮幕", "Blackout")
        case .backup: return L("备用画面", "Backup")
        case .blackBackup: return L("备用黑场", "Black backup")
        case .freeze: return L("定格", "Held frame")
        case .score: return L("成绩", "Score")
        case .picture: return L("结算画面", "Outcome")
        case .resultBlack: return L("结算黑场", "Outcome blackout")
        }
    }
    var isBlack: Bool { self == .blackout || self == .blackBackup || self == .resultBlack }
}

struct ProgramStamp: Equatable {
    let page: UUID
    let generation: Int
    let time: Double
    let kind: ProgramKind
    var revision = 0
    func matches(_ other: Self) -> Bool {
        page == other.page && generation == other.generation && kind == other.kind && revision == other.revision
    }
}

extension ShowPlayer {
    func programKind(curtain: Bool = true) -> ProgramKind {
        if curtain && blackout { return .blackout }
        if curtain && backupVisible { return hasBackupImage ? .backup : .blackBackup }
        if flow.outcome?.policy.screen == .black { return .resultBlack }
        if transitionProgress < 1 { return .transition }
        switch flow.outcome?.policy.screen {
        case .lastFrame: return .freeze
        case .score: return .score
        case .picture: return .picture
        default: return .slide
        }
    }
    var currentProgramStamp: ProgramStamp {
        .init(page: page.id, generation: generation, time: time, kind: programKind(), revision: programRevision)
    }
}

/// 来自当前观众窗口的提交回执。遮幕走不透明覆盖层，优先于正在上传的旧帧。
/// 交换屏幕/恢复信号时先废弃旧窗口许可，防止迟到的上传污染新窗口监看。
final class ProgramMonitor: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    private var deadlineScheduled = false
    private var stallAnnounced = false
    private(set) var attached = false
    private(set) var stamp: ProgramStamp?
    private(set) var image: NSImage?
    private(set) var uploads = 0
    private(set) var failedUploads = 0
    private(set) var failurePending = false
    private var deferredPreview = false
    private(set) var lastCommit: Double?
    private(set) var lagMS: Double?
    private(set) var size: CGSize?
    private(set) var pendingSince: Double?
    private var lastPreview = -Double.infinity
    private var owner: ObjectIdentifier?

    func attach(_ surface: AudienceSurface) {
        detach()
        owner = ObjectIdentifier(surface)
        attached = true
        surface.monitor = self
        objectWillChange.send()
    }
    func detach() {
        guard attached else { return }
        owner = nil; attached = false; image = nil; stamp = nil; lastPreview = -.infinity
        pendingSince = nil; lagMS = nil; size = nil; lastCommit = nil
        failurePending = false; deferredPreview = false; stallAnnounced = false
        objectWillChange.send()
    }
    func began(_ surface: AudienceSurface, at now: Double) {
        guard owner == ObjectIdentifier(surface) else { return }
        pendingSince = now
        scheduleDeadline()
    }
    // 放映暂停或媒体中断时，没有下一次 tick 可以刷新“等待新帧”。同一时间至多
    // 有一次检查。若期间已改为另一帧，则按仍在途的那一帧重新计算剩余时间。
    private func scheduleDeadline() {
        guard !deadlineScheduled, let start = pendingSince else { return }
        deadlineScheduled = true
        let wait = max(0.001, start + Self.tolerance - CACurrentMediaTime())
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            self.deadlineScheduled = false
            guard let start = self.pendingSince else { return }
            guard CACurrentMediaTime() - start >= Self.tolerance else {
                self.scheduleDeadline()
                return
            }
            self.stallAnnounced = true
            self.objectWillChange.send()
        }
    }
    func failed(_ surface: AudienceSurface) {
        guard owner == ObjectIdentifier(surface) else { return }
        failedUploads += 1; pendingSince = nil; failurePending = true; stallAnnounced = false
        objectWillChange.send()
    }
    func commit(_ surface: AudienceSurface, frame: RenderFrame, bitmap: NSBitmapImageRep?,
                reused: Bool = false, now: Double = CACurrentMediaTime()) {
        guard owner == ObjectIdentifier(surface), let submitted = frame.program else { return }
        let changed = stamp?.matches(submitted) != true || failurePending || stallAnnounced
        let hadDelay = stamp.map { abs($0.time - submitted.time) > Self.tolerance } ?? false
        failurePending = false; stallAnnounced = false
        stamp = submitted
        if frame.blackout {
            image = nil; pendingSince = nil; lastCommit = now; deferredPreview = false
            if changed { objectWillChange.send() }
            return
        }
        if !reused {
            uploads += 1
            if let start = pendingSince { lagMS = max(0, now - start) * 1000 }
            pendingSince = nil
        }
        lastCommit = now
        guard let bitmap else { return }
        if !reused { size = CGSize(width: bitmap.pixelsWide, height: bitmap.pixelsHigh) }
        // 从已合成的图像抽取，既不重新解码视频，也不推进游戏时钟。
        // 最后一张动态帧有可能在限频内变成静帧；复用时仍须补采这一帧。
        if !reused { deferredPreview = true }
        if changed || image == nil || (!reused && hadDelay) || (deferredPreview && now - lastPreview >= 1 / 15.0) {
            image = Self.miniature(bitmap)
            lastPreview = now
            deferredPreview = false
            objectWillChange.send()
        }
    }
    // 连续帧允许短暂的单次提交时间，跨页、遮幕、手动动画步骤不使用这段容差。
    static let tolerance = 0.10
    /// RGBA8，保留信号画幅和上下黑边。传入位图下次渲染会复用，必须独立拷贝。
    static func miniature(_ source: NSBitmapImageRep) -> NSImage? {
        guard source.pixelsWide > 0, source.pixelsHigh > 0, source.bitsPerPixel == 32,
              let bytes = source.bitmapData else { return nil }
        let scale = min(1.0, 640.0 / Double(source.pixelsWide), 320.0 / Double(source.pixelsHigh))
        let w = max(1, Int((Double(source.pixelsWide) * scale).rounded()))
        let h = max(1, Int((Double(source.pixelsHigh) * scale).rounded()))
        let dst = StageRenderer.makeBitmap(size: .init(width: w, height: h))
        guard let out = dst.bitmapData else { return nil }
        let sy = source.pixelsHigh, sx = source.pixelsWide
        let strideIn = source.bytesPerRow, strideOut = dst.bytesPerRow
        for row in 0..<h {
            let y = min(sy - 1, (2 * row + 1) * sy / (2 * h))
            let a = UnsafeRawPointer(bytes.advanced(by: y * strideIn)).assumingMemoryBound(to: UInt32.self)
            let b = UnsafeMutableRawPointer(out.advanced(by: row * strideOut)).assumingMemoryBound(to: UInt32.self)
            for col in 0..<w { b[col] = a[min(sx - 1, (2 * col + 1) * sx / (2 * w))] }
        }
        let image = NSImage(size: dst.size)
        image.addRepresentation(dst)
        return image
    }
}

struct ProgramComparison {
    enum Source { case local, surface, protected, disconnected }
    let source: Source
    let kind: ProgramKind?
    let pending: Bool
    let diverged: Bool
    private(set) var failed = false

    init(model: EditorStore, player: ShowPlayer, now: Double = CACurrentMediaTime()) {
        let output = player.outputMeter
        if model.outputLocked {
            source = model.outputIsExternal ? .protected : .disconnected
            kind = model.outputIsExternal ? (player.hasBackupImage ? .backup : .blackBackup) : nil
            pending = false; diverged = true
        } else if output.attached {
            source = .surface
            let current = player.currentProgramStamp
            kind = output.stamp?.kind
            let stalled = output.pendingSince.map { now - $0 >= ProgramMonitor.tolerance } ?? false
            let behind = output.stamp.map { abs($0.time - current.time) > ProgramMonitor.tolerance } ?? false
            failed = output.failurePending
            pending = failed || output.stamp?.matches(current) != true || stalled || behind
            diverged = pending || kind != .slide
        } else {
            source = .local
            kind = player.programKind()
            pending = false; diverged = kind != .slide
        }
    }
    var label: String {
        if source == .disconnected { return L("信号不可用", "No output signal") }
        if source == .protected { return L("待恢复", "On standby") }
        if failed { return L("画面提交失败", "Frame submission failed") }
        if pending { return L("等待新帧", "Updating") }
        return kind?.title ?? L("等待画面", "Waiting for output")
    }
    var title: String {
        source == .local ? L("输出预览", "Output Preview") : L("观众输出", "Audience Output")
    }
    var tint: Color {
        if failed || source == .disconnected || kind?.isBlack == true { return PresenterStyle.alert }
        if pending || kind == .backup || source == .protected { return PresenterStyle.caution }
        return PresenterStyle.live
    }
}

/// 状态不同时强制并列；同一画面可以固定监看。下页、推进和输出恢复始终可用。
struct ProgramRail<Flow: View, Controls: View>: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var player: ShowPlayer
    @ObservedObject var monitor: ProgramMonitor
    let layout: PresenterLayout
    @Binding var showOutput: Bool
    let flow: () -> Flow
    let controls: () -> Controls
    @AppStorage("Muxu.PinProgramMonitor") private var pinned = false
    @State private var blackoutPulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let state = ProgramComparison(model: model, player: player)
        let compare = pinned || state.diverged
        let isBlackout = player.blackout
        return VStack(alignment: .leading, spacing: 0) {
            if compare {
                HStack(spacing: 7) {
                    Circle().fill(state.tint).frame(width: 7, height: 7)
                    Text(state.title).fontWeight(.semibold).fixedSize()
                    Spacer(minLength: 2)
                    Text(state.label).lineLimit(1).foregroundStyle(state.tint)
                        .font(.system(size: layout.smallSize, weight: .medium))
                    pin
                }.frame(height: layout.compact ? 36 : 43)
                program(state)
                    .overlay(Rectangle().strokeBorder(isBlackout ? PresenterStyle.alert.opacity(reduceMotion ? 1 : (blackoutPulse ? 1 : 0.4)) : state.tint.opacity(0.7),
                                                      lineWidth: isBlackout ? 3 : 1.5))
                    .onAppear {
                        if isBlackout && !reduceMotion {
                            withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) { blackoutPulse = true }
                        }
                    }
                    .onChange(of: isBlackout) { _, active in
                        if active && !reduceMotion {
                            blackoutPulse = false
                            withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) { blackoutPulse = true }
                        } else {
                            withAnimation(.none) { blackoutPulse = false }
                        }
                    }
                    .help(L("观众窗显示软件最后一次提交的画面。本机排练显示待输出的内容。请另行核对投影实况。",
                            "The audience window shows the last submitted image. Local rehearsal previews the intended output. Verify the projector separately."))
                if state.pending, let kind = state.kind {
                    Text(L("仍显示", "Still showing") + "  ·  " + kind.title)
                        .font(.system(size: layout.smallSize)).foregroundStyle(state.tint).lineLimit(1).padding(.top, 5)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    upcoming(compact: compare)
                    PresenterStyle.rule
                    flow()
                }
            }.frame(maxWidth: .infinity)
            PresenterStyle.rule
            controls()
        }.font(.system(size: layout.textSize))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, layout.margin).background(PresenterStyle.rail)
    }
    private var pin: some View {
        Button { pinned.toggle() } label: {
            Image(systemName: pinned ? "pin.fill" : "pin")
                .font(.system(size: 12)).foregroundStyle(pinned ? PresenterStyle.blue : PresenterStyle.secondary)
                .frame(width: 22, height: 26).contentShape(Rectangle())
        }.buttonStyle(.plain).help(pinned ? L("画面相同时自动合并", "Combine matching views automatically") : L("始终显示两幅画面", "Always show both views"))
            .accessibilityLabel(L("固定观众监看", "Pin audience monitor"))
            .accessibilityValue(pinned ? L("已固定", "Pinned") : L("自动", "Automatic"))
    }
    private func program(_ state: ProgramComparison) -> some View {
        ZStack {
            Color.black
            switch state.source {
            case .disconnected:
                VStack(spacing: 5) {
                    Image(systemName: "display.trianglebadge.exclamationmark")
                    Text(L("未连接，无法确认画面", "Disconnected · Image unavailable"))
                        .font(.system(size: layout.smallSize))
                }.foregroundStyle(PresenterStyle.secondary)
            case .protected:
                CleanStage(frame: player.backupFrame())
            case .local:
                CleanStage(frame: player.frame())
            case .surface:
                if let image = monitor.image, state.kind?.isBlack != true {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                } else if state.kind == nil {
                    Text(L("正在准备输出", "Preparing output")).font(.caption)
                }
            }
        }
        .frame(maxWidth: .infinity).frame(height: layout.nextHeight).clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.title + " · " + state.label)
    }
    private func upcoming(compact: Bool) -> some View {
        let next = player.nextPage
        let title = next.map { PresenterCue.index(player.index + 2) + "  " + PresenterCue.name($0) }
        return VStack(alignment: .leading, spacing: 0) {
            if compact {
                HStack(spacing: 10) {
                    if let next {
                        Image(nsImage: player.assets.nextFrame(next)).resizable().interpolation(.high)
                            .frame(width: layout.compact ? 86.4 : 112, height: layout.compact ? 27 : 35)
                            .overlay(Rectangle().stroke(PresenterStyle.line))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Label(L("下一页", "Next Slide"), systemImage: "speaker.slash")
                            .foregroundStyle(PresenterStyle.secondary).font(.system(size: layout.smallSize))
                        Text(title ?? L("已到最后一页", "Last slide")).fontWeight(.medium)
                            .lineLimit(1).help(title ?? "")
                    }
                    Spacer(minLength: 0)
                }.padding(.vertical, layout.compact ? 10 : 14)
            } else {
                HStack(spacing: 7) {
                    Text(L("下一页", "Next Slide")).font(.system(size: layout.textSize + 1, weight: .semibold))
                    Spacer()
                    Label(L("静音首帧", "Muted still"), systemImage: "speaker.slash")
                        .font(.system(size: layout.smallSize)).foregroundStyle(PresenterStyle.secondary)
                    pin
                }.frame(height: layout.caption)
                ZStack {
                    Color.black
                    if let next {
                        Image(nsImage: player.assets.nextFrame(next)).resizable().interpolation(.high)
                            .frame(width: layout.nextHeight * 3.2, height: layout.nextHeight)
                    } else {
                        Text(L("已到最后一页", "Last slide")).foregroundStyle(PresenterStyle.secondary)
                    }
                }.frame(height: layout.nextHeight).clipped().overlay(Rectangle().strokeBorder(PresenterStyle.line))
                if let title {
                    Text(title).font(.system(size: layout.textSize + 2, weight: .semibold)).lineLimit(1)
                        .help(title).padding(.top, 12)
                }
            }
            if let next, !next.notes.isEmpty {
                Text(next.notes).foregroundStyle(PresenterStyle.secondary).lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, compact ? 0 : 6).padding(.bottom, 12)
            } else if !compact { Color.clear.frame(height: 12) }
        }
    }
}
