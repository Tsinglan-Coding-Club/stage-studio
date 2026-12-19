import AppKit
import SwiftUI

/// 预览使用自己的单调时间。暂停和拖动均不接管文稿播放头。
struct TransitionPreviewClock {
    private(set) var progress = 1.0
    private(set) var start: Double?
    mutating func seek(_ position: Double) {
        start = nil
        progress = position.isFinite ? min(1, max(0, position)) : 1
    }
    mutating func play(at now: Double, duration: Double, restart: Bool = false) {
        guard duration.isFinite, duration > 0 else { seek(1); return }
        if restart || progress == 1 { progress = 0 }
        start = now - progress * duration
    }
    mutating func tick(at now: Double, duration: Double) {
        guard let start else { return }
        guard duration > 0, now < start + duration else { seek(1); return }
        progress = min(1, max(0, (now - start) / duration))
    }
}

/// 悬停只有临时状态；迟到的离开、唤醒、缩略图复用均不能改变文稿。
struct TransitionHover {
    private(set) var candidate: TransitionKind?
    private(set) var active: TransitionKind?
    mutating func clear() { candidate = nil; active = nil }
    mutating func track(_ kind: TransitionKind, inside: Bool, selected: TransitionKind, reduceMotion: Bool) {
        if !inside {
            if candidate == kind { clear() }
            return
        }
        guard !reduceMotion, kind != selected else { clear(); return }
        if candidate != kind { candidate = kind; active = nil }
    }
    mutating func activate(_ kind: TransitionKind, selected: TransitionKind) {
        guard kind == candidate, kind != selected else { return }
        active = kind
    }
    func style(on page: StagePage) -> SlideTransitionStyle? {
        guard let active, page.transition != active else { return nil }
        var trial = page
        trial.transition = active
        return SlideTransitionStyle(trial)
    }
}

/// 在打开预览时冻结静音的相邻页。普通效果复用整页图片，神奇移动保留各对象的独立位置。
struct TransitionPreviewFrames {
    private let previous: NSImage
    private let current: NSImage
    private let layer = StageLayer(kind: .image, name: "", assetID: UUID(), transform: .full)
    private var source: MagicMoveSnapshot?
    private var target: RenderFrame?

    init(previous: NSImage?, current: NSImage) {
        self.previous = previous ?? StageRenderer.image(RenderFrame(page: StagePage(background: "#000000")), width: 32)
        self.current = current
    }
    init(model: EditorStore) {
        let index = model.pageIndex
        let current = model.project.resolvedPage(model.page)
        guard index > 0 else {
            self.init(previous: nil, current: model.assets.thumbnail(current))
            return
        }
        let previous = model.project.resolvedPage(model.project.pages[index - 1])
        self.init(previousFrame: model.assets.editFrame(previous), currentFrame: model.assets.editFrame(current))
    }
    init(previousFrame: RenderFrame, currentFrame: RenderFrame, width: Int = 960) {
        let move = MagicMoveSnapshot(previous: previousFrame, destination: currentFrame.page)
        previous = StageRenderer.image(move?.previous ?? previousFrame, width: width)
        source = move
        if move != nil {
            var still = currentFrame
            // 演出时按目标页时钟实时取姿态。编辑预览只显示选定的静帧，不启动进退场和媒体。
            if still.editing {
                for index in still.page.layers.indices {
                    let pose = still.page.layers[index].pose(at: still.time, includeMotion: false)
                    still.page.layers[index].transform = pose
                    still.page.layers[index].keyframes = []
                    still.page.layers[index].start = 0
                    still.page.layers[index].duration = 0
                    still.page.layers[index].entrance = .none
                    still.page.layers[index].exit = .none
                }
                still.editing = false
            }
            let frozen = MagicMoveSnapshot.frozen(still)
            current = StageRenderer.image(frozen, width: width)
            target = frozen
        } else {
            current = StageRenderer.image(currentFrame, width: width)
        }
    }
    func frame(_ settings: SlideTransitionStyle, progress: Double) -> RenderFrame {
        if settings.kind == .magicMove, settings.seconds > 0, let source, var result = target {
            settings.apply(to: &result.page)
            result.previous = previous
            result.magicMove = source
            result.transitionProgress = progress
            return result
        }
        let page = StagePage(background: "#000000", layers: [layer], transition: settings.kind,
                             transitionDuration: settings.seconds, transitionDirection: settings.direction,
                             transitionEasing: settings.easing)
        let image = settings.seconds == 0 && progress == 0 ? previous : current
        return RenderFrame(page: page, image: { _ in image }, previous: previous, transitionProgress: progress)
    }
}

private struct TransitionMonitor: NSViewRepresentable {
    let frame: RenderFrame
    final class Monitor: NSView {
        var content: RenderFrame?
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            guard let content, let context = NSGraphicsContext.current?.cgContext else { return }
            StageRenderer.draw(content, in: context, size: bounds.size)
        }
    }
    func makeNSView(context: Context) -> Monitor { Monitor() }
    func updateNSView(_ view: Monitor, context: Context) {
        view.content = frame
        view.needsDisplay = true
    }
}

struct TransitionPreview: View {
    let model: EditorStore
    let settings: SlideTransitionStyle
    let trial: SlideTransitionStyle?
    let repeatPreview: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frames: TransitionPreviewFrames?
    @State private var clock = TransitionPreviewClock()
    @State private var temporary = TransitionPreviewClock()
    @State private var continueAfterHover = false
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var playing: Bool { clock.start != nil }
    private var progress: Binding<Double> {
        Binding(get: { clock.progress }, set: { clock.seek($0) })
    }
    private func play(restart: Bool = false) {
        clock.play(at: now, duration: settings.seconds, restart: restart)
    }
    private func refresh() {
        continueAfterHover = false
        if reduceMotion { clock.seek(1) }
        else { play(restart: true) }
    }
    var body: some View {
        VStack(spacing: 5) {
            Color.black.aspectRatio(StageRenderer.nativeSize.width / StageRenderer.nativeSize.height, contentMode: .fit)
                .overlay {
                    if let frames {
                        TransitionMonitor(frame: frames.frame(trial ?? settings,
                                                             progress: trial == nil ? clock.progress : temporary.progress))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("静音转场预览", "Muted transition preview"))
            HStack(spacing: 6) {
                if let trial {
                    Label(trial.kind.title, systemImage: "eye").fontWeight(.medium).foregroundStyle(StudioStyle.accent)
                    Spacer()
                    Text(L("仅试看 · 单击应用", "Preview only · Click to apply"))
                } else if settings.seconds > 0 {
                    GlyphButton(icon: playing ? "pause.fill" : "play.fill",
                                hint: playing ? L("暂停预览", "Pause Preview") : L("播放预览", "Play Preview")) {
                        if playing { clock.seek(clock.progress) } else { play() }
                    }
                    GlyphButton(icon: "stop.fill", hint: L("停止并回到起点", "Stop and Rewind")) { clock.seek(0) }
                    Slider(value: progress, in: 0...1, onEditingChanged: { if $0 { clock.seek(clock.progress) } })
                        .accessibilityLabel(L("转场进度", "Transition progress"))
                    Text(String(format: "%.2f / %.2f", clock.progress * settings.seconds, settings.seconds) + L(" 秒", " s"))
                        .monospacedDigit().fixedSize()
                } else {
                    Picker(L("静态画面", "Still frame"), selection: progress) {
                        Text(model.pageIndex == 0 ? L("黑场", "Black") : L("前页", "Previous")).tag(0.0)
                        Text(L("本页", "Current")).tag(1.0)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 170)
                    Spacer()
                    Text(L("立即切换", "Instant cut"))
                }
            }.frame(height: 26).foregroundStyle(StudioStyle.muted)
        }
        .onAppear {
            frames = TransitionPreviewFrames(model: model)
            refresh()
        }
        .onChange(of: settings) { _, _ in refresh() }
        .onChange(of: repeatPreview) { _, _ in play(restart: true) }
        .onChange(of: reduceMotion) { _, disabled in if disabled { clock.seek(1); continueAfterHover = false } }
        .onChange(of: trial) { old, new in
            if let new {
                if old == nil {
                    continueAfterHover = playing
                    clock.seek(clock.progress)
                }
                temporary.play(at: now, duration: new.seconds, restart: true)
            } else {
                temporary.seek(1)
                if continueAfterHover && !reduceMotion { play() }
                continueAfterHover = false
            }
        }
        .task(id: temporary.start) {
            while let trial, temporary.start != nil && !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 16_666_667) } catch { return }
                guard !Task.isCancelled else { return }
                temporary.tick(at: now, duration: trial.seconds)
            }
        }
        .onDisappear { clock.seek(1); temporary.seek(1) }
        .task(id: clock.start) {
            while playing && !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 16_666_667) } catch { return }
                guard !Task.isCancelled else { return }
                clock.tick(at: now, duration: settings.seconds)
            }
        }
    }
}
