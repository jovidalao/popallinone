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
            // Screen Recording only takes effect after a restart, so an unfinished guide picks up where the user left.
            step: AppSettings.shared.hasCompletedOnboarding ? .access : .resume(accessibility: permissions.isAccessibilityGranted, screenRecording: permissions.isScreenRecordingGranted),
            onFinish: { [weak self] in
                AppSettings.shared.hasCompletedOnboarding = true
                self?.window?.close()
                self?.window = nil
            }
        )

        let win = Self.makeWindow(view)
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
    case access, select, brush, ai, finish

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
        "Select this sentence, then let go.",
        "选中这句话，然后松手。"
    )
    @State private var question = L("Why is the sky blue at noon and red at sunset?", "为什么中午的天是蓝的，傍晚却是红的？")
    /// The AIs that can answer: what is on this Mac, or websites when there is nothing.
    @State private var aiRoutes: [AIRouteMenuItem] = []
    @State private var didAsk = false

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
            _ = await LoginShellPathResolver.shared.ensureResolved()
            let all = AppCoordinator.shared.buildAIRouteMenuItems(for: askPayload)
            let chosen = settings.defaultAIRoute(in: all)?.id
            let here = all.filter { $0.isInstalledApp || $0.id.hasPrefix("route.cli.") || ($0.id == chosen && $0.answersHere) }
            aiRoutes = here.isEmpty ? all : here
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
                title(L("Let it read what", "允许读取"), L("you select", "选中的文字"))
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
            case .select:
                title(L("Now select", "现在选"), L("some text", "一段文字"))
                text(L("Drag across the sentence on the right. The action bar appears where you let go, and works the same in every app.",
                       "划选右边的句子，动作栏会在松手的地方弹出，在任何 App 里都一样。"), palette)
                if didSelect { done(L("It works. Try a button on the bar.", "成功了，点一下动作栏上的按钮试试。")) }
                else if !permissions.isAccessibilityGranted { text(L("This needs access to selected text. Go back to turn it on.", "需要先开启权限，请返回上一步。"), palette, small: true) }
            case .brush:
                title(L("Can’t select it?", "选不中的，"), L("Draw on it", "画一笔"), mark: .brush)
                HStack(spacing: 6) {
                    ForEach(Array(settings.shortcutDisplay(for: .smartBrush).enumerated()), id: \.offset) { keycap(String($0.element), palette) }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(settings.shortcutDisplay(for: .smartBrush))
                text(L("Press the shortcut, then highlight the words on the right to copy them out, or circle the volcano to keep a screenshot.",
                       "按下快捷键，涂抹右边的字就能取出文字，圈住火山就能留下截图。"), palette)
                if didBrush {
                    done(L("Got it. The result stays on screen until you close it.", "取到了。结果会留在屏幕上，直到你关闭它。"))
                } else if !permissions.isScreenRecordingGranted {
                    Button(L("Allow Screen Recording", "允许屏幕录制")) { permissions.requestScreenRecordingPermission() }
                        .buttonStyle(PopPrimaryButtonStyle()).controlSize(.large)
                    text(L("Used only while you draw. If macOS asks to reopen the app, this guide continues here.",
                           "只在你画的时候使用。如果 macOS 要求重新打开 App，引导会从这里继续。"), palette, small: true)
                }
            case .ai:
                title(L("Ask the AI", "问 AI，"), L("you already have", "用你已有的"))
                if aiRoutes.isEmpty {
                    text(L("No AI found on this Mac. Connect one later in Settings › AI & Services.", "没有在这台 Mac 上找到 AI。以后可以在「设置 › AI 与服务」里连接。"), palette)
                } else {
                    text(L("Nothing to sign up for. Polish, summarize and explain go to the one you pick.", "不用另外注册。润色、总结、解释都交给你选的这一个。"), palette)
                    ScrollView {
                        VStack(spacing: 2) { ForEach(aiRoutes) { aiRow($0, palette) } }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: min(CGFloat(aiRoutes.count) * 36, 198))
                    if didAsk {
                        done(L("Asked. It works the same on anything you select.", "问出去了。选中任何内容都能这样问。"))
                    } else {
                        Button(L("Ask the Question on the Right", "试着问右边这句")) { ask() }.buttonStyle(PopSecondaryButtonStyle()).controlSize(.large)
                    }
                }
            case .finish:
                title(L("You’re ready", "准备好了"))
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

    private var askPayload: CapturePayload {
        // Where the paper on the right is, so that an answer opens beside it.
        let window = NSApp.windows.first { $0.identifier == OnboardingWindowController.windowID }?.frame ?? .zero
        return CapturePayload(
            source: .keyboardSelection, text: question,
            anchorRectOnScreen: CGRect(x: window.maxX - 468, y: window.midY - 83, width: 406, height: 166), screenFrame: window
        )
    }

    private func ask() {
        guard let route = settings.defaultAIRoute(in: aiRoutes) else { return }
        AppCoordinator.shared.executeAIRoute(
            route, on: askPayload, customPromptTemplate: L("Answer in one or two short sentences:\n\n{{text}}", "用一两句话回答：\n\n{{text}}"), question: question
        )
        withAnimation(reduceMotion ? nil : PopMotion.surfaceReveal) { didAsk = true }
    }

    private func aiRow(_ route: AIRouteMenuItem, _ palette: PopPalette) -> some View {
        let chosen = settings.defaultAIRoute(in: aiRoutes)?.id == route.id
        return Button {
            settings.setDefaultAIRoute(route.id)
            didAsk = false
        } label: {
            HStack(spacing: 8) {
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(chosen ? Color.accentColor : palette.secondaryText)
                Text(route.title).foregroundStyle(palette.primaryText)
                Spacer(minLength: 8)
                Text(route.answersHere ? L("Answers right here", "就地显示回答") : route.isInstalledApp ? L("Opens the app", "打开 App 回答") : L("Opens the website", "打开网页回答"))
                    .font(.system(size: 12)).foregroundStyle(palette.secondaryText)
            }
            .font(.system(size: 14)).lineLimit(1)
            .padding(.horizontal, 8).frame(height: 34)
            .background(chosen ? Color.accentColor.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: PopRadius.sm, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PopTactileButtonStyle(pressedScale: 1))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// The words that matter carry the mark of the gesture: a selection, or a stroke of Screen Brush.
    private func title(_ s: String, _ marked: String? = nil, mark: PopMarkedText.Mark = .selection) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(s)
            if let marked { PopMarkedText(marked, mark: mark).id(marked) }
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
                let ready = switch step { case .access: permissions.isAccessibilityGranted; case .select: didSelect; case .ai: true; default: didBrush }
                if ready { Button(L("Continue", "继续")) { go(next) }.buttonStyle(PopPrimaryButtonStyle()).keyboardShortcut(.defaultAction) }
                else { Button(L("Skip", "跳过")) { go(next) }.buttonStyle(PopSecondaryButtonStyle()) }
            } else {
                Button(L("Start Using It", "开始使用"), action: onFinish).buttonStyle(PopPrimaryButtonStyle()).keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: Right

    private static func picture(_ name: String) -> NSImage {
        Bundle.module.url(forResource: name, withExtension: "webp").flatMap(NSImage.init(contentsOf:)) ?? NSImage()
    }
    private static let desk = picture("guide-desk")
    static let poster = picture("guide-poster")

    private var stage: some View {
        ZStack {
            Image(nsImage: Self.desk).resizable().aspectRatio(contentMode: .fill).accessibilityHidden(true)
            switch step {
            case .access: accessPicture
            case .select: paper($practice)
            case .brush: brushPicture
            case .ai: paper($question)
            case .finish: finishPicture
            }
        }
    }

    /// The list in System Settings, so the user knows what to look for there.
    private var accessPicture: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(PermissionManager.accessibilityName()).font(.system(size: 16, weight: .semibold)).padding(.bottom, 4)
            Text(PermissionManager.usesOverrideList
                ? L("Apps that override system and app protections can fully control your Mac and apps.", "覆盖系统和App保护的App可完全控制Mac和App。")
                : L("Allow the applications below to control your computer.", "允许下面的应用程序控制你的电脑。"))
                .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).foregroundStyle(.black.opacity(0.55)).padding(.bottom, 16)
            VStack(spacing: 0) {
                row(on: true, blank: true)
                Divider()
                row(on: permissions.isAccessibilityGranted, blank: false)
                Divider()
                row(on: false, blank: true)
                if PermissionManager.usesOverrideList {
                    Divider()
                    HStack(spacing: 14) { Image(systemName: "plus"); Image(systemName: "minus").opacity(0.4); Spacer() }
                        .font(.system(size: 13, weight: .medium)).padding(.horizontal, 14).frame(height: 32)
                }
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
        .accessibilityLabel(L("Picture of the \(PermissionManager.accessibilityName()) list in System Settings with PopAllInOne in it", "示意图：系统设置的「\(PermissionManager.accessibilityName())」列表，其中有 PopAllInOne"))
    }

    private func row(on: Bool, blank: Bool) -> some View {
        HStack(spacing: 12) {
            if blank {
                RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous).fill(.black.opacity(0.09)).frame(width: 28, height: 28)
                Capsule().fill(.black.opacity(0.09)).frame(width: on ? 96 : 72, height: 9)
            } else {
                PopAppIcon()
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "PopAllInOne").font(.system(size: 14, weight: .medium))
                    if on && PermissionManager.usesOverrideList {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                            Text(L("Control your entire Mac and all apps", "控制整台Mac和所有App")).foregroundStyle(.black.opacity(0.55))
                        }
                        .font(.system(size: 11))
                    }
                }
            }
            Spacer()
            if PermissionManager.usesOverrideList {
                Image(systemName: "info.circle").font(.system(size: 14)).foregroundStyle(.black.opacity(blank ? 0.2 : 0.45))
            } else { Capsule().fill(on ? Color(red: 0.2, green: 0.78, blue: 0.35) : .black.opacity(0.14)).frame(width: 38, height: 22)
                .overlay(alignment: on ? .trailing : .leading) { Circle().fill(.white).padding(2).shadow(color: .black.opacity(0.2), radius: 1, y: 1) }
                .opacity(blank ? 0.45 : 1) }
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
        .background(blank ? .clear : Color.accentColor.opacity(0.12))
    }

    private func paper(_ sentence: Binding<String>) -> some View {
        TextEditor(text: sentence)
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

    /// A real poster (WPA, 1938, public domain): words that a mouse cannot select, and something worth circling.
    private var brushPicture: some View {
        Image(nsImage: Self.poster).resizable().aspectRatio(contentMode: .fit)
            .frame(width: 470)
            .clipShape(RoundedRectangle(cornerRadius: PopRadius.md, style: .continuous))
            .shadow(color: .black.opacity(0.36), radius: 30, y: 16)
            .accessibilityLabel(L("A national park poster with a volcano and a list of activities", "国家公园海报：一座火山和一份活动列表"))
    }

    private var finishPicture: some View {
        VStack(alignment: .trailing, spacing: 10) {
            HStack(spacing: 18) {
                Spacer()
                Image(nsImage: .popStatusIcon()).renderingMode(.template).foregroundStyle(.black)
                    .frame(width: 34, height: 26)
                    .background(.white, in: RoundedRectangle(cornerRadius: PopRadius.xs, style: .continuous))
                Image(systemName: "wifi").font(.system(size: 14, weight: .medium))
                Image(systemName: "battery.75percent").font(.system(size: 16))
                Text(Date.now, format: .dateTime.weekday().hour().minute()).font(.system(size: 14, weight: .medium)).monospacedDigit()
            }
            .padding(.horizontal, 20)
            .frame(height: 44)
            .foregroundStyle(.white)
            .background(Color.black.opacity(0.34))
            Spacer()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Picture of the menu bar with the PopAllInOne icon highlighted", "示意图：菜单栏里高亮的 PopAllInOne 图标"))
    }
}
