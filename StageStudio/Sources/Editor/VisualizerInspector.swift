import SwiftUI

/// 音乐可视化图层属性检查器。
struct VisualizerInspector: View {
    @Binding var config: VisualizerConfig
    var status: ExternalFrameStatus = .stopped
    var audioTracks: [StageLayer] = []
    var onStopListening: (() -> Void)? = nil
    var audioSourceName: String? = nil
    var onApplySocketPath: ((String) -> Void)? = nil

    var body: some View {
        InspectorBlock(L("音乐可视化", "Music Visualizer")) {
            PropertyRow(L("样式", "Style")) {
                Picker(L("样式", "Style"), selection: $config.style) {
                    ForEach(VisualizerStyle.allCases) { style in
                        Label(style.title, systemImage: style.icon).tag(style)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }

            PropertyRow(L("音频来源", "Audio Source")) {
                Picker(L("音频来源", "Audio Source"), selection: $config.sourceTrackID) {
                    Text(L("自动选择", "Automatic")).tag(nil as UUID?)
                    ForEach(audioTracks) { track in
                        Text(track.name).tag(Optional(track.id))
                    }
                    if let id = config.sourceTrackID, !audioTracks.contains(where: { $0.id == id }) {
                        Text(L("音轨已丢失", "Missing track")).tag(Optional(id))
                    }
                }.labelsHidden()
            }

            if config.style != .externalFeed || config.externalSource.fallback == .spectrumBars {
                PropertyRow(L("主色", "Primary Color")) {
                    ColorPicker(
                        L("主色", "Primary Color"),
                        selection: Binding(
                            get: { Color(hex: config.primaryHex) },
                            set: { config.primaryHex = $0.studioHex }
                        ),
                        supportsOpacity: false
                    )
                    .labelsHidden()
                    Text(config.primaryHex)
                        .monospaced()
                        .font(.caption)
                        .foregroundStyle(StudioStyle.muted)
                }

                PropertyRow(L("辅色", "Secondary Color")) {
                    ColorPicker(
                        L("辅色", "Secondary Color"),
                        selection: Binding(
                            get: { Color(hex: config.secondaryHex) },
                            set: { config.secondaryHex = $0.studioHex }
                        ),
                        supportsOpacity: false
                    )
                    .labelsHidden()
                    Text(config.secondaryHex)
                        .monospaced()
                        .font(.caption)
                        .foregroundStyle(StudioStyle.muted)
                }

                VStack(alignment: .leading, spacing: 4) {
                    PropertyRow(L("频段数量", "Bar Count")) {
                        Text("\(config.barCount)")
                            .monospacedDigit()
                            .foregroundStyle(StudioStyle.white)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(config.barCount) },
                            set: { config.barCount = Int($0.rounded()) }
                        ),
                        in: Double(VisualizerConfig.barCountRange.lowerBound)...Double(VisualizerConfig.barCountRange.upperBound)
                    )
                }

                VStack(alignment: .leading, spacing: 4) {
                    PropertyRow(L("平滑度", "Smoothing")) {
                        Text("\(Int((config.smoothing * 100).rounded()))%")
                            .monospacedDigit()
                            .foregroundStyle(StudioStyle.white)
                    }
                    Slider(
                        value: $config.smoothing.roundedForSlider(100),
                        in: VisualizerConfig.smoothingRange
                    )
                }

                VStack(alignment: .leading, spacing: 4) {
                    PropertyRow(L("灵敏度增益", "Gain")) {
                        Text(String(format: "%.1f×", config.gain))
                            .monospacedDigit()
                            .foregroundStyle(StudioStyle.white)
                    }
                    Slider(
                        value: $config.gain.roundedForSlider(10),
                        in: VisualizerConfig.gainRange
                    )
                }

                Toggle(L("响应节拍脉冲", "Beat Pulse Reaction"), isOn: $config.reactiveToBeats)
                    .font(.system(size: 12.5))
            }
        }

        if config.style == .externalFeed {
            externalSourceBlock
        }
    }

    private var externalSourceBlock: some View {
        InspectorBlock(L("外部画面源（本机 IPC）", "External Feed (Local IPC)")) {
            PropertyRow(L("状态", "Status")) {
                statusBadge
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(L("Unix 域套接字路径", "Unix Socket Path"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudioStyle.muted)
                TextField(
                    VisualizerExternalSource.defaultSocketPath,
                    text: $config.externalSource.socketPath
                )
                .textFieldStyle(FieldStyle())
                .font(.system(size: 11.5, design: .monospaced))

                if !config.externalSource.isValidSocketPath {
                    Text(L("须以 / 开头且不超过 103 字节。", "Must start with / and be at most 103 bytes."))
                        .font(.caption)
                        .foregroundStyle(StudioStyle.amber)
                }
            }

            if let onApplySocketPath {
                Button {
                    onApplySocketPath(config.externalSource.socketPath)
                } label: {
                    Label(L("应用并重新监听", "Apply & Listen"), systemImage: "arrow.triangle.2.circlepath")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(StudioButtonStyle(compact: true))
                .disabled(!config.externalSource.isValidSocketPath)
            }

            if let onStopListening {
                Button(L("停止预览监听", "Stop Preview Listener"), action: onStopListening)
                    .buttonStyle(StudioButtonStyle(compact: true))
            }

            NumericBox(
                label: L("超时回退", "Idle Timeout"),
                value: $config.externalSource.idleTimeout,
                range: 0.1...60.0,
                suffix: L("秒", "s")
            )

            PropertyRow(L("回退方式", "Fallback")) {
                Picker(L("回退方式", "Fallback"), selection: $config.externalSource.fallback) {
                    ForEach(VisualizerFallback.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }

            Text(L("仅接受本机 AF_UNIX BGRA 帧流，不开放任何网络端口。", "Accepts local AF_UNIX BGRA frames only. No network ports are opened."))
                .studioText()
        }
    }

    private var statusBadge: some View {
        let color = badgeColor
        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(status.title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.28), lineWidth: 0.75))
    }

    private var badgeColor: Color {
        switch status {
        case .receiving: return StudioStyle.teal
        case .connected, .listening: return StudioStyle.accent
        case .fallback: return StudioStyle.amber
        case .failed: return StudioStyle.danger
        case .stopped: return StudioStyle.muted
        }
    }
}
