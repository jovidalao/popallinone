import SwiftUI
import AppKit

// MARK: - Welcome guide

@MainActor
public final class OnboardingWindowController {
    public static let shared = OnboardingWindowController()
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    private init() {}

    public func show() {
        if let window {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }

        let permissions = PermissionManager.shared
        permissions.refreshPermissions()
        let view = OnboardingFlowView(
            settings: .shared, permissions: permissions,
            // Screen Recording only takes effect after a restart, so an unfinished guide picks up where the user left.
            step: AppSettings.shared.hasCompletedOnboarding ? .access : .resume(accessibility: permissions.isAccessibilityGranted, screenRecording: permissions.isScreenRecordingGranted),
            onFinish: { [weak self] in
                AppSettings.shared.hasCompletedOnboarding = true
                self?.window?.close()
                self?.window = nil
            }
        )

        let win = NSWindow(
            contentRect: CGRect(origin: .zero, size: OnboardingFlowView.size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.title = L("Welcome to PopAllInOne", "欢迎使用 PopAllInOne")
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.contentViewController = NSHostingController(rootView: view)
        win.center()
        win.isReleasedWhenClosed = false
        // Closing with the red button: done if selection already works (it can be reopened from Settings → General);
        // without Accessibility nothing works yet, so it comes back next launch.
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if PermissionManager.shared.isAccessibilityGranted || AXIsProcessTrusted() {
                    AppSettings.shared.hasCompletedOnboarding = true
                }
                if let token = self?.closeObserver { NotificationCenter.default.removeObserver(token) }
                self?.closeObserver = nil
                self?.window = nil
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
        self.window = win
    }
}

enum OnboardingStep: Int, CaseIterable {
    case access, select, brush, finish

    static func resume(accessibility: Bool, screenRecording: Bool) -> Self {
        guard accessibility else { return .access }
        return screenRecording ? .brush : .select
    }
}

/// What to do on the left, the thing itself on the right. The practice text and picture are real targets:
/// the guide's window stays visible to selection and to Screen Brush.
struct OnboardingFlowView: View {
    static let size = CGSize(width: 880, height: 560)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: PermissionManager
    @State var step: OnboardingStep
    @State var didSelect = false
    @State var didBrush = false
    let onFinish: () -> Void

    @State private var practice = L(
        "Select this sentence with your mouse, then let go.",
        "选中这句话，然后松手。"
    )
    @State private var foundAI: [String] = []

    var body: some View {
        let _ = settings.appLanguage
        let palette = PopPalette(colorScheme: scheme)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                PopWordmark(size: 17)
                    .padding(.top, 20)
                Spacer(minLength: 0)
                instructions(palette)
                Spacer(minLength: 0)
                footer(palette)
            }
            .padding(EdgeInsets(top: 28, leading: 32, bottom: 26, trailing: 28))
            .frame(width: 350)
            .frame(maxHeight: .infinity)

            stage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(palette.windowCanvas)
        .ignoresSafeArea()
        .environment(\.locale, settings.effectiveLocale)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in permissions.refreshPermissions() }
        .onChange(of: permissions.isAccessibilityGranted) { _, granted in
            guard granted, step == .access else { return }
            NSApp.activate(ignoringOtherApps: true) // System Settings is still in front
            go(.select)
        }
        .onReceive(AppCoordinator.shared.$lastDiagnostic.dropFirst()) { found in
            switch found?.source {
            case .mouseSelection, .keyboardSelection: if step == .select { didSelect = true }
            case .brushOCR: if step == .brush { didBrush = true }
            default: break
            }
        }
        .onReceive(RecentCapturesStore.shared.$items.dropFirst()) { items in
            if step == .brush, items.first?.source == .brushLasso { didBrush = true }
        }
        .task {
            foundAI = [("claude", "Claude Code"), ("codex", "Codex")].filter { LoginShellPathResolver.shared.resolveExecutable($0.0) != nil }.map(\.1)
                + DesktopAppAIRunner.discoverTargets().filter(\.isInstalledLocally).map(\.name)
        }
    }

    private func go(_ next: OnboardingStep) {
        withAnimation(reduceMotion ? nil : PopMotion.surfaceReveal) { step = next }
    }

    // MARK: Left

    @ViewBuilder
    private func instructions(_ palette: PopPalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            switch step {
            case .access:
                title(L("Let it see what you select", "先让它看见你选中的文字"))
                text(L("PopAllInOne needs Accessibility access to read selected text and to put a replacement back. It reads only when you select something.",
                       "PopAllInOne 需要「辅助功能」权限，才能读取选中的文字、写回替换结果。只在你选中内容时读取。"), palette)
                if permissions.isAccessibilityGranted {
                    done(L("Accessibility is on", "辅助功能已开启"))
                } else {
                    Button(L("Turn On Accessibility", "开启辅助功能")) { permissions.requestAccessibilityPermission() }
                        .buttonStyle(PopPrimaryButtonStyle()).controlSize(.large)
                    text(L("Turn on PopAllInOne in the list. This guide moves on by itself.", "在列表里打开 PopAllInOne，引导会自动进入下一步。"), palette, small: true)
                }
            case .select:
                title(L("Now select some text", "现在选一段文字"))
                text(L("Drag across the sentence on the right. The bar appears where you let go, and works the same in every app.",
                       "用鼠标划过右边的句子，松手的地方就会弹出动作栏。在其他 App 里也一样。"), palette)
                if didSelect { done(L("It works. Try a button on the bar.", "成功了，点一下动作栏上的按钮试试。")) }
                else if !permissions.isAccessibilityGranted { text(L("This needs Accessibility access. Go back to turn it on.", "需要先开启「辅助功能」，请返回上一步。"), palette, small: true) }
            case .brush:
                title(L("Can’t select it? Draw on it", "选不中的，画一笔"))
                HStack(spacing: 6) {
                    ForEach(Array(settings.shortcutDisplay(for: .smartBrush).enumerated()), id: \.offset) { keycap(String($0.element), palette) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(settings.shortcutDisplay(for: .smartBrush))
                text(L("Press the shortcut, then highlight the words on the right to copy them out, or circle the drawing to keep a screenshot.",
                       "按下快捷键，涂抹右边的字就能取出文字，圈住图案就能留下截图。"), palette)
                if didBrush {
                    done(L("Got it. The result stays on screen until you close it.", "取到了。结果会留在屏幕上，直到你关闭它。"))
                } else if !permissions.isScreenRecordingGranted {
                    Button(L("Allow Screen Recording", "允许屏幕录制")) { permissions.requestScreenRecordingPermission() }
                        .buttonStyle(PopPrimaryButtonStyle()).controlSize(.large)
                    text(L("Used only while you draw. If macOS asks to reopen the app, this guide continues here.",
                           "只在你画的时候使用。如果 macOS 要求重新打开 App，引导会从这里继续。"), palette, small: true)
                }
            case .finish:
                title(L("You’re ready", "准备好了"))
                text(L("PopAllInOne has no window of its own. It waits in the menu bar.", "PopAllInOne 没有主窗口，平时待在菜单栏里。"), palette)
                VStack(alignment: .leading, spacing: 10) {
                    shortcut(.smartBrush, L("Draw on the screen", "屏幕画笔"), palette)
                    shortcut(.keyboardSummon, L("Show the bar without the mouse", "不用鼠标，直接弹出动作栏"), palette)
                    shortcut(.showHistory, L("Open history", "打开历史记录"), palette)
                }
                .padding(.vertical, 6)
                Toggle(L("Open at login", "登录时自动打开"), isOn: Binding(get: { settings.launchAtLoginEnabled }, set: { settings.launchAtLoginEnabled = $0 }))
                    .toggleStyle(PopSwitchToggleStyle(showsLabel: true))
                    .font(.system(size: 14))
                if !foundAI.isEmpty {
                    text(L("Found on this Mac, ready for Ask AI: \(foundAI.joined(separator: ", ")).", "已在本机找到，可直接用于「问 AI」：\(foundAI.joined(separator: "、"))。"), palette, small: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func title(_ s: String) -> some View {
        Text(s).font(.system(size: 26, weight: .bold)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    private func text(_ s: String, _ palette: PopPalette, small: Bool = false) -> some View {
        Text(s).font(.system(size: small ? 12 : 14)).lineSpacing(small ? 2 : 4)
            .foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
    }

    private func done(_ s: String) -> some View {
        Label(s, systemImage: "checkmark.circle.fill")
            .font(.system(size: 14, weight: .medium)).foregroundStyle(scheme == .dark ? Color.green : Color(red: 0.09, green: 0.42, blue: 0.25))
            .fixedSize(horizontal: false, vertical: true)
            .transition(.opacity)
    }

    private func keycap(_ key: String, _ palette: PopPalette) -> some View {
        Text(key).font(.system(size: 20, weight: .semibold))
            .frame(width: 44, height: 44)
            .background(palette.cardSurface, in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous).strokeBorder(palette.hairlineBorder))
    }

    private func shortcut(_ action: AppShortcutAction, _ label: String, _ palette: PopPalette) -> some View {
        HStack(spacing: 10) {
            PopKeycapBadge(settings.shortcutDisplay(for: action)).frame(width: 62, alignment: .leading)
            Text(label).font(.system(size: 14))
        }
        .accessibilityElement(children: .combine)
    }

    private func footer(_ palette: PopPalette) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(OnboardingStep.allCases, id: \.self) { s in
                    Circle().fill(s == step ? Color.accentColor : palette.primaryText.opacity(0.16)).frame(width: 7, height: 7)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Step \(step.rawValue + 1) of \(OnboardingStep.allCases.count)", "第 \(step.rawValue + 1) 步，共 \(OnboardingStep.allCases.count) 步"))
            Spacer()
            if let back = OnboardingStep(rawValue: step.rawValue - 1) {
                Button(L("Back", "上一步")) { go(back) }.buttonStyle(PopSecondaryButtonStyle())
            }
            if let next = OnboardingStep(rawValue: step.rawValue + 1) {
                let ready = switch step { case .access: permissions.isAccessibilityGranted; case .select: didSelect; default: didBrush }
                if ready { Button(L("Continue", "继续")) { go(next) }.buttonStyle(PopPrimaryButtonStyle()).keyboardShortcut(.defaultAction) }
                else { Button(L("Skip", "跳过")) { go(next) }.buttonStyle(PopSecondaryButtonStyle()) }
            } else {
                Button(L("Start Using It", "开始使用"), action: onFinish).buttonStyle(PopPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: Right

    private static let blue = Color(red: 0.106, green: 0.341, blue: 0.839), sky = Color(red: 0.498, green: 0.69, blue: 1), deep = Color(red: 0.059, green: 0.239, blue: 0.651)
    private static let marker = Color(red: 1, green: 0.902, blue: 0), night = Color(red: 0.063, green: 0.067, blue: 0.078)

    @ViewBuilder
    private var stage: some View {
        switch step {
        case .access: ZStack { blueprint; accessPicture }
        case .select: ZStack { blueprint; selectPaper }
        case .brush: ZStack {
            Self.marker
            Canvas { context, size in
                let strokes: [(CGFloat, CGFloat, Color)] = [(70, 64, Color(red: 0.949, green: 0.812, blue: 0)), (size.height - 76, 92, Color(red: 1, green: 0.949, blue: 0.478))]
                for (y, width, color) in strokes {
                    let wave = Path { $0.move(to: CGPoint(x: -60, y: y)); $0.addCurve(to: CGPoint(x: size.width + 60, y: y - 14), control1: CGPoint(x: size.width * 0.3, y: y - 70), control2: CGPoint(x: size.width * 0.6, y: y + 66)) }
                    context.stroke(wave, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
                }
            }
            .accessibilityHidden(true)
            brushPicture
        }
        case .finish: ZStack(alignment: .topTrailing) { Self.night; finishPicture }
        }
    }

    private var blueprint: some View {
        ZStack(alignment: .bottomLeading) {
            Self.blue
            Rectangle().fill(Self.deep).frame(width: 190, height: 170).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            Rectangle().fill(Self.sky).frame(width: 260, height: 190)
            VStack(spacing: -1) { Circle().fill(Self.marker).frame(width: 18, height: 18); Rectangle().fill(Self.marker).frame(width: 5, height: 200) }.offset(x: 251)
        }
        .accessibilityHidden(true)
    }

    /// The list in System Settings, so the user knows what to look for there.
    private var accessPicture: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("Accessibility", "辅助功能")).font(.system(size: 16, weight: .semibold)).padding(.bottom, 4)
            Text(L("Allow the applications below to control your computer.", "允许下面的应用程序控制你的电脑。")).font(.system(size: 12)).foregroundStyle(.black.opacity(0.55)).padding(.bottom, 16)
            VStack(spacing: 0) {
                row(on: true, blank: true)
                Divider()
                row(on: permissions.isAccessibilityGranted, blank: false)
                Divider()
                row(on: false, blank: true)
            }
            .background(Color.black.opacity(0.035), in: RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
        }
        .padding(24)
        .frame(width: 400)
        .foregroundStyle(.black.opacity(0.88))
        .background(.white, in: RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 30, y: 16)
        .environment(\.colorScheme, .light)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Picture of the Accessibility list in System Settings with PopAllInOne in it", "示意图：系统设置的「辅助功能」列表，其中有 PopAllInOne"))
    }

    private func row(on: Bool, blank: Bool) -> some View {
        HStack(spacing: 12) {
            if blank {
                RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous).fill(.black.opacity(0.09)).frame(width: 28, height: 28)
                Capsule().fill(.black.opacity(0.09)).frame(width: on ? 96 : 72, height: 9)
            } else {
                PopAppIcon()
                Text(verbatim: "PopAllInOne").font(.system(size: 14, weight: .medium))
            }
            Spacer()
            Capsule().fill(on ? Color(red: 0.2, green: 0.78, blue: 0.35) : .black.opacity(0.14)).frame(width: 38, height: 22)
                .overlay(alignment: on ? .trailing : .leading) { Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.2), radius: 1, y: 1) }
                .opacity(blank ? 0.45 : 1)
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
        .background(blank ? .clear : Self.marker.opacity(0.4))
    }

    private var selectPaper: some View {
        TextEditor(text: $practice)
            .font(.system(size: 26, weight: .semibold))
            .lineSpacing(8)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .frame(width: 350, height: 110)
            .padding(28)
            .background(.white, in: RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous))
            .shadow(color: .black.opacity(0.28), radius: 30, y: 16)
            .environment(\.colorScheme, .light)
            .accessibilityLabel(L("Practice text", "练习文字"))
    }

    /// A picture of a paused lecture: words that a mouse cannot select.
    private var brushPicture: some View {
        ZStack(alignment: .topLeading) {
            Color(red: 0.086, green: 0.192, blue: 0.29)
            Canvas { context, _ in
                let air = CGPoint(x: 250, y: 216)
                func line(_ to: CGPoint, from: CGPoint, _ color: Color) {
                    context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(color), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                }
                context.fill(Path(ellipseIn: CGRect(x: 336, y: 112, width: 64, height: 64)), with: .color(Color(red: 1, green: 0.784, blue: 0.239)))
                line(air, from: CGPoint(x: 338, y: 160), Color(red: 1, green: 0.973, blue: 0.886))
                for end in [CGPoint(x: 206, y: 190), CGPoint(x: 212, y: 236), CGPoint(x: 252, y: 266), CGPoint(x: 286, y: 254)] { line(end, from: air, Color(red: 0.42, green: 0.694, blue: 1)) }
                context.fill(Path(ellipseIn: CGRect(x: 243, y: 209, width: 14, height: 14)), with: .color(Color(red: 1, green: 0.973, blue: 0.886)))
                context.fill(Path(ellipseIn: CGRect(x: -80, y: 290, width: 580, height: 260)), with: .color(Color(red: 0.255, green: 0.494, blue: 0.365)))
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Why is the sky blue?", "天空为什么是蓝色的？")).font(.system(size: 26, weight: .bold))
                Text(L("Air scatters blue light the most.", "空气最容易散射蓝光。")).font(.system(size: 17))
            }
            .foregroundStyle(Color(red: 1, green: 0.973, blue: 0.886))
            .padding(28)
        }
        .frame(width: 430, height: 340)
        .clipShape(RoundedRectangle(cornerRadius: PopRadius.lg, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 30, y: 16)
    }

    private var finishPicture: some View {
        VStack(alignment: .trailing, spacing: 10) {
            HStack(spacing: 18) {
                Spacer()
                Image(nsImage: .popStatusIcon()).renderingMode(.template).foregroundStyle(.black)
                    .frame(width: 34, height: 26)
                    .background(Self.marker, in: RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))
                Image(systemName: "wifi").font(.system(size: 14, weight: .medium))
                Image(systemName: "battery.75percent").font(.system(size: 16))
                Text(Date.now, format: .dateTime.weekday().hour().minute()).font(.system(size: 14, weight: .medium)).monospacedDigit()
            }
            .padding(.horizontal, 20)
            .frame(height: 44)
            .foregroundStyle(.white)
            .background(Color.white.opacity(0.12))
            Spacer()
            HStack { PopWordmark(size: 32).environment(\.colorScheme, .dark).foregroundStyle(.white); Spacer() }
                .padding(32)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Picture of the menu bar with the PopAllInOne icon highlighted", "示意图：菜单栏里高亮的 PopAllInOne 图标"))
    }
}
