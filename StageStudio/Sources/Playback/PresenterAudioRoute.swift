import CoreAudio
import SwiftUI

/// 仅读取本机声明的默认输出名称。它无法证明返听或外部音响已接通。
struct PresenterAudioRoute: View {
    var silent: Bool
    var interrupted: Bool
    @State private var deviceName: String?
    var body: some View {
        let label = silent ? L("无声排练", "Silent Rehearsal") : interrupted ? L("音频已中断", "Audio interrupted") : deviceName ?? L("系统默认输出", "Default Output")
        Label(label, systemImage: silent || interrupted ? "speaker.slash" : "speaker.wave.2")
            .lineLimit(1).truncationMode(.middle)
            .foregroundStyle(interrupted ? PresenterStyle.alert : PresenterStyle.secondary)
            .help(silent || interrupted ? label : L("系统默认音频输出  ", "Default audio output  ") + label)
            .task(id: interrupted) {
                guard !silent, !interrupted else { return }
                while !Task.isCancelled {
                    let current = await Task.detached(priority: .utility) { Self.defaultOutputName() }.value
                    if !Task.isCancelled && current != deviceName { deviceName = current }
                    do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
                }
            }
    }
    static func defaultOutputName() -> String? {
        AudioDeviceProfile.read()?.name
    }
}
