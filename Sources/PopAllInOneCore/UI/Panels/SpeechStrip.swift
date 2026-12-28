import SwiftUI

/// Up while something is read aloud: a sentence back or forward, pause, the place in the text, speed, voice, stop.
/// Read to the end, it stays a moment for those who want to hear it again.
struct SpeechStrip: View {
    @ObservedObject var player: TTSServicePlayer
    @ObservedObject var settings: AppSettings
    @State private var dragged: Double?
    @State private var isHovered = false

    var body: some View {
        let fg = popForegroundColor(for: settings.appearancePreset), bySentence = player.knowsSentences
        HStack(spacing: 2) {
            Group {
                button(bySentence ? "backward.end.fill" : "gobackward.5",
                       bySentence ? L("Previous Sentence", "上一句") : L("Back 5 Seconds", "后退 5 秒")) { player.skip(-1) }
                if player.isLoading {
                    ProgressView().controlSize(.mini).frame(width: 28, height: 24)
                } else if player.hasEnded {
                    button("arrow.counterclockwise", L("Read Again", "重新朗读")) { player.togglePause() }
                } else {
                    button(player.isPaused ? "play.fill" : "pause.fill", player.isPaused ? L("Resume", "继续") : L("Pause", "暂停")) { player.togglePause() }
                }
                button(bySentence ? "forward.end.fill" : "goforward.5",
                       bySentence ? L("Next Sentence", "下一句") : L("Forward 5 Seconds", "前进 5 秒")) { player.skip(1) }
                position.padding(.horizontal, 6)
            }
            .disabled(player.isLoading)

            menu(L("Reading Speed", "朗读速度"), now: player.speed.formatted() + "×") {
                Picker("", selection: Binding(get: { player.speed }, set: { player.setSpeed($0) })) {
                    ForEach(TTSServicePlayer.speeds, id: \.self) { Text($0.formatted() + "×").tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text(player.speed.formatted() + "×")
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .frame(width: 44, height: 24)
            }

            if bySentence {
                menu(L("Voice", "音色"), now: player.voice?.name ?? "") {
                    Picker("", selection: Binding(get: { player.voice?.identifier ?? "" }, set: { player.setVoice($0) })) {
                        ForEach(player.voices, id: \.identifier) { Text($0.title).tag($0.identifier) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    Divider()
                    Button(L("More Voices…", "更多音色…")) {
                        SettingsWindowController.shared.open(tab: SettingsWindowController.providersTab, providerSubTab: .tts)
                    }
                } label: {
                    PopIconView("speech", size: 14, color: fg).frame(width: 28, height: 24)
                }
            }

            Button { player.stop() } label: {
                PopIconView("x", size: 11, color: fg.opacity(0.6)).frame(width: 28, height: 24)
            }
            .help(L("Stop Reading", "停止朗读"))
            .accessibilityLabel(L("Stop Reading", "停止朗读"))
        }
        .buttonStyle(PopTactileButtonStyle(hoverShape: AnyShape(Capsule())))
        .padding(4)
        .foregroundStyle(fg)
        .popNativeSurface(preset: settings.appearancePreset, shape: .capsule)
        .onHover { isHovered = $0 }
        .padding(10)
        .environment(\.locale, settings.effectiveLocale)
        .task(id: [player.hasEnded, isHovered]) {
            guard player.hasEnded, !isHovered, (try? await Task.sleep(for: .seconds(4))) != nil, player.hasEnded else { return }
            player.stop()
        }
    }

    /// The reading goes on while the knob is dragged and moves when it is let go.
    private var position: some View {
        TimelineView(.animation(minimumInterval: 0.2, paused: player.isPaused || player.isLoading)) { _ in
            Slider(value: Binding(get: { dragged ?? player.progress }, set: { dragged = $0 })) { isEditing in
                guard !isEditing, let place = dragged else { return }
                dragged = nil
                player.seek(to: place)
            }
        }
        .controlSize(.mini)
        // One quiet colour: the system would turn the accent grey whenever the strip is not the key window.
        .tint(popForegroundColor(for: settings.appearancePreset).opacity(0.6))
        .environment(\.appearsActive, true)
        .frame(width: 120)
        .accessibilityLabel(L("Position", "朗读进度"))
        .accessibilityAdjustableAction { player.skip($0 == .increment ? 1 : -1) }
    }

    private func button(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12)).frame(width: 28, height: 24)
        }
        .help(help)
        .accessibilityLabel(help)
    }

    private func menu<Content: View, Name: View>(
        _ help: String, now: String, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Name
    ) -> some View {
        // Named on the label: a menu that shows only an icon is otherwise missing for VoiceOver.
        Menu(content: content) { label().accessibilityElement().accessibilityLabel(help + ", " + now) }
            .menuStyle(.button)
            .buttonStyle(PopTactileButtonStyle(pressedScale: 1, hoverShape: AnyShape(Capsule())))
            .menuIndicator(.hidden)
            .help(help)
    }
}
