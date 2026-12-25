import SwiftUI
import AppKit

// MARK: - Welcome guide

@MainActor
public final class OnboardingWindowController {
    public static let shared = OnboardingWindowController()
    static let windowID = NSUserInterfaceItemIdentifier("guide")
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    private init() {}

    static func makeWindow(_ view: OnboardingFlowView) -> NSWindow {
        let win = NSWindow(
            contentRect: CGRect(origin: .zero, size: OnboardingFlowView.size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.identifier = windowID
        win.title = L("Welcome to PopAllInOne", "欢迎使用 PopAllInOne")
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        let host = NSHostingController(rootView: view)
        host.safeAreaRegions = [] // or the title bar's height is added again as an empty strip at the bottom
        win.contentViewController = host
        win.setContentSize(OnboardingFlowView.size) // still zero here, and then `center` puts a corner in the middle
        return win
    }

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
            onFinish: { [weak self] in
                AppSettings.shared.hasCompletedOnboarding = true
                self?.window?.close()
                self?.window = nil
            }
        )

        let win = Self.makeWindow(view)
        win.center()
        win.isReleasedWhenClosed = false
        // Closing with the red button: done if selection already works (it can be reopened from Settings → About);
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

/// What it does first, then the one permission it needs for that.
enum OnboardingStep: Int, CaseIterable {
    case select, brush, access, finish
}

/// What it does in words on the left, the same playing by itself on the right. Nothing has to be tried to go on.
///
/// All pages are there from the start and only move: a SwiftUI transition builds the next page in its first frames.
struct OnboardingFlowView: View {
    static let size = CGSize(width: 880, height: 560)
    static let stageSize = CGSize(width: 530, height: 560)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var settings: AppSettings
    @ObservedObject var permissions: PermissionManager
    @State var step = OnboardingStep.select
    /// Stops the demos at this moment, for pictures.
    var moment: Double?
    let onFinish: () -> Void

    /// Who AI actions go to, once this Mac has been looked through.
    @State private var ai: AIRouteMenuItem?

    var body: some View {
        let _ = settings.appLanguage
        let palette = PopPalette(colorScheme: scheme)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                PopWordmark(size: 17)
                    .padding(.top, 20)
                ZStack(alignment: .leading) {
                    ForEach(OnboardingStep.allCases, id: \.self) { page in
                        let current = page == step
                        instructions(page, palette)
                            .disabled(!current)
                            // The old words are gone before the new ones come, or both would be read at once.
                            .animation(reduceMotion ? nil : current ? .easeOut(duration: 0.3).delay(0.16) : .easeOut(duration: 0.14)) { $0.opacity(current ? 1 : 0) }
                            .offset(x: distance(page) * 44)
                            .accessibilityHidden(!current)
                    }
                }
                .frame(maxHeight: .infinity)
                footer(palette)
            }
            .padding(EdgeInsets(top: 28, leading: 32, bottom: 26, trailing: 28))
            .frame(width: Self.size.width - Self.stageSize.width)
            .frame(maxHeight: .infinity)

            ZStack {
                // Further away than what lies on it, so it moves less.
                Image(nsImage: Self.desk).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: Self.stageSize.width + 90, height: Self.stageSize.height)
                    .offset(x: (1.5 - CGFloat(step.rawValue)) * 28)
                    .accessibilityHidden(true)
                ForEach(OnboardingStep.allCases, id: \.self) { page in
                    demo(page)
                        .frame(width: Self.stageSize.width, height: Self.stageSize.height)
                        .offset(x: distance(page) * Self.stageSize.width)
                        .accessibilityHidden(page != step)
                }
            }
            .frame(width: Self.stageSize.width, height: Self.stageSize.height)
            .clipped()
            .allowsHitTesting(false) // clipping only hides what sticks out: the desk picture still took clicks meant for the left side
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background(palette.windowCanvas)
        .ignoresSafeArea()
        .environment(\.locale, settings.effectiveLocale)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in permissions.refreshPermissions() }
        .onChange(of: permissions.isAccessibilityGranted) { _, granted in
            guard granted, step == .access else { return }
            NSApp.activate(ignoringOtherApps: true) // System Settings is still in front
            go(.finish)
        }
        .task {
            _ = await LoginShellPathResolver.shared.ensureResolved()
            let payload = CapturePayload(source: .keyboardSelection, text: SelectDemo.sentence, anchorRectOnScreen: .zero, screenFrame: .zero)
            ai = settings.defaultAIRoute(in: AppCoordinator.shared.buildAIRouteMenuItems(for: payload))
        }
    }

    private func distance(_ page: OnboardingStep) -> CGFloat { CGFloat(page.rawValue - step.rawValue) }

    private func go(_ next: OnboardingStep) {
        withAnimation(reduceMotion ? nil : PopMotion.pageTurn) { step = next }
    }

    // MARK: Left

    private func instructions(_ page: OnboardingStep, _ palette: PopPalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            switch page {
            case .select:
                title(L("Select text,", "选中文字，"), L("act on it", "直接处理"), on: page)
                text(L("Select in any app and a bar appears where you let go. Copy, translate, search or have AI explain it from there.",
                       "在任何 App 里划选，松手就弹出动作栏。复制、翻译、搜索、让 AI 解释，都在上面。"), palette)
                if let ai {
                    text(L("Explain and other AI actions go to \(ai.title). You can change that in Settings › AI & Services.", "解释等 AI 动作会交给 \(ai.title)，可以在「设置 › AI 与服务」里换。"), palette, small: true)
                }
            case .brush:
                title(L("Can’t select it?", "选不中的，"), L("Draw on it", "画一笔"), mark: .brush, on: page)
                text(L("Press \(settings.shortcutDisplay(for: .smartBrush)). Highlight words to take them out as text, or circle anything to keep it as a screenshot.",
                       "按 \(settings.shortcutDisplay(for: .smartBrush))，涂抹就能取出文字，圈住就能留下截图。"), palette)
                if !permissions.isScreenRecordingGranted {
                    text(L("macOS asks for Screen Recording the first time you draw.", "第一次画的时候，macOS 会请你允许屏幕录制。"), palette, small: true)
                }
            case .access:
                title(L("Let it read what", "允许读取"), L("you select", "选中的文字"), on: page)
                text(L("PopAllInOne needs \(PermissionManager.accessibilityName()) to read selected text and to put a replacement back. It reads only when you select something.",
                       "PopAllInOne 需要「\(PermissionManager.accessibilityName())」权限，才能读取选中的文字、写回替换结果。只在你选中内容时读取。"), palette)
                if permissions.isAccessibilityGranted {
                    done(L("Access is on", "权限已开启"))
                } else {
                    Button(L("Turn On Access", "开启权限")) { permissions.requestAccessibilityPermission() }
                        .buttonStyle(PopPrimaryButtonStyle()).controlSize(.large)
                    if PermissionManager.usesOverrideList {
                        text(L("1. Click + and choose PopAllInOne under Recently Requested.\n2. Choose Override System Protections. Choose Apps would limit it to the apps you pick.\n3. Click OK beside each item, then Allow, and enter your password.",
                               "1. 点按 +，在「最近请求」里选 PopAllInOne。\n2. 选「覆盖系统保护」。「选取App」只会让它在你选的 App 里工作。\n3. 逐条点「好」，再点「允许」，输入密码。"), palette, small: true)
                        text(L("macOS shows this warning for most apps that work across your other apps. This guide moves on by itself.",
                               "大多数要跨 App 工作的软件，macOS 都会显示这段警告。完成后引导会自动进入下一步。"), palette, small: true)
                    } else {
                        text(L("Turn on PopAllInOne in the list. This guide moves on by itself.", "在列表里打开 PopAllInOne，引导会自动进入下一步。"), palette, small: true)
                    }
                }
            case .finish:
                title(L("You’re ready", "准备好了"), on: page)
                text(L("PopAllInOne has no window of its own. It waits in the menu bar.", "PopAllInOne 没有主窗口，平时待在菜单栏里。"), palette)
                VStack(alignment: .leading, spacing: 10) {
                    shortcut(.smartBrush, L("Screen Brush", "屏幕画笔"), palette)
                    shortcut(.keyboardSummon, L("Show the action bar without the mouse", "不用鼠标，直接弹出动作栏"), palette)
                    shortcut(.showHistory, L("Open history", "打开历史记录"), palette)
                }
                .padding(.vertical, 6)
                Toggle(L("Open at login", "登录时自动打开"), isOn: Binding(get: { settings.launchAtLoginEnabled }, set: { settings.launchAtLoginEnabled = $0 }))
                    .toggleStyle(PopSwitchToggleStyle(showsLabel: true))
                    .font(.system(size: 14))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The words that matter carry the mark of the gesture: a selection, or a stroke of Screen Brush.
    private func title(_ s: String, _ marked: String? = nil, mark: PopMarkedText.Mark = .selection, on page: OnboardingStep) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(s)
            if let marked { PopMarkedText(marked, mark: mark, isDrawn: page == step) }
        }
        .font(.system(size: 32, weight: .bold))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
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
                    Capsule().fill(s == step ? Color.accentColor : palette.primaryText.opacity(0.16)).frame(width: s == step ? 20 : 7, height: 7)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Step \(step.rawValue + 1) of \(OnboardingStep.allCases.count)", "第 \(step.rawValue + 1) 步，共 \(OnboardingStep.allCases.count) 步"))
            Spacer()
            if let back = OnboardingStep(rawValue: step.rawValue - 1) {
                Button(L("Back", "上一步")) { go(back) }.buttonStyle(PopSecondaryButtonStyle())
            }
            if let next = OnboardingStep(rawValue: step.rawValue + 1) {
                if step != .access || permissions.isAccessibilityGranted { Button(L("Continue", "继续")) { go(next) }.buttonStyle(PopPrimaryButtonStyle()).keyboardShortcut(.defaultAction) }
                else { Button(L("Skip", "跳过")) { go(next) }.buttonStyle(PopSecondaryButtonStyle()) }
            } else {
                Button(L("Start Using It", "开始使用"), action: onFinish).buttonStyle(PopPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: Right

    private static let desk = Bundle.module.url(forResource: "guide-desk", withExtension: "webp").flatMap(NSImage.init(contentsOf:)) ?? NSImage()

    @ViewBuilder private func demo(_ page: OnboardingStep) -> some View {
        let playing = page == step
        switch page {
        case .select: SelectDemo(playing: playing, moment: moment, ai: ai.flatMap { $0.answersHere ? $0.title : nil })
        case .brush: BrushDemo(playing: playing, moment: moment, keys: settings.shortcutDisplay(for: .smartBrush).map(String.init))
        case .access: AccessDemo(playing: playing, moment: moment, granted: permissions.isAccessibilityGranted)
        case .finish: MenuBarDemo(playing: playing, moment: moment)
        }
    }
}
