import SwiftUI

/// Up while something is read aloud: pause, speed, stop. Gone when the reading ends.
struct SpeechStrip: View {
    @ObservedObject var player: TTSServicePlayer
    @ObservedObject var settings: AppSettings

    var body: some View {
        let fg = popForegroundColor(for: settings.appearancePreset)
        HStack(spacing: 2) {
            Button { player.togglePause() } label: {
                Group {
                    if player.isLoading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: player.isPaused ? "play.fill" : "pause.fill").font(.system(size: 12))
                    }
                }
                .frame(width: 28, height: 24)
                .contentShape(Capsule())
            }
            .disabled(player.isLoading)
            .help(player.isPaused ? L("Resume", "继续") : L("Pause", "暂停"))
            .accessibilityLabel(player.isPaused ? L("Resume", "继续") : L("Pause", "暂停"))

            // One click, one step faster; after the fastest it is back to normal.
            Button {
                let speeds = TTSServicePlayer.speeds
                player.setSpeed(speeds.first { $0 > player.speed } ?? speeds[0])
            } label: {
                Text(player.speed.formatted() + "×")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .frame(width: 44, height: 24)
                    .contentShape(Capsule())
            }
            .help(L("Reading Speed", "朗读速度"))
            .accessibilityLabel(L("Reading speed \(player.speed.formatted()) times", "朗读速度 \(player.speed.formatted()) 倍"))

            Button { player.stop() } label: {
                PopIconView("x", size: 11, color: fg.opacity(0.6))
                    .frame(width: 28, height: 24)
                    .contentShape(Capsule())
            }
            .help(L("Stop Reading", "停止朗读"))
            .accessibilityLabel(L("Stop Reading", "停止朗读"))
        }
        .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Capsule())))
        .padding(4)
        .foregroundStyle(fg)
        .popNativeSurface(preset: settings.appearancePreset, shape: .capsule)
        .padding(10)
        .environment(\.locale, settings.effectiveLocale)
    }
}
