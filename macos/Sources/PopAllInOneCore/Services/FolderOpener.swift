import Foundation
import AppKit

/// Opens a folder to work in it: a coding agent or a terminal. It starts only when the user picks it, and gets nothing but the folder.
struct FolderOpener: Identifiable, Equatable {
    enum Way: Equatable {
        /// The app gets the folder as if it was dropped on its icon.
        case app(URL)
        /// The app's own link for this. The path follows.
        case link(String)
        /// A session of a command line agent, in the terminal from the settings.
        case cli(CLIToolConfig)
    }

    /// Every button and menu entry that opens a folder is called this and the id of the opener.
    static let prefix = "special.open_folder."
    private static let lastKey = "folder.opener"
    private static let systemTerminal = "com.apple.Terminal"
    private static let warp = "dev.warp.Warp-Stable"

    let id: String
    let name: String
    let way: Way

    /// By bundle ID. The settings offer the same ones.
    static var terminals: [(id: String, name: String)] {
        [
            ("com.mitchellh.ghostty", "Ghostty"),
            (systemTerminal, L("Terminal", "系统终端")),
            ("com.googlecode.iterm2", "iTerm2"),
            (warp, "Warp")
        ]
    }

    /// What this Mac has: the command line agents that the settings allow, the apps, then the terminals.
    static func installed(
        cliTools: [CLIToolConfig],
        app: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
        opensLink: (URL) -> Bool = { NSWorkspace.shared.urlForApplication(toOpen: $0) != nil },
        program: (String) -> String? = { LoginShellPathResolver.shared.resolveExecutable($0) }
    ) -> [FolderOpener] {
        func linked(_ id: String, _ name: String, _ link: String) -> FolderOpener? {
            URL(string: link).map(opensLink) == true ? FolderOpener(id: id, name: name, way: .link(link)) : nil
        }
        var found = cliTools
            .filter { $0.isEnabled && $0.kind != .custom && program($0.executableNameOrPath) != nil }
            .map { FolderOpener(id: $0.id, name: $0.name, way: .cli($0)) }
        found += [
            linked("app.claude", "Claude", "claude://code/new?folder="),
            linked("app.codex", "Codex", "codex://threads/new?path="),
            app("com.todesktop.230313mzl4w4u92").map { FolderOpener(id: "app.cursor", name: "Cursor", way: .app($0)) }
        ].compactMap { $0 }
        found += terminals.compactMap { terminal in
            app(terminal.id).map { FolderOpener(id: terminal.id, name: terminal.name, way: terminal.id == warp ? .link("warp://action/new_window?path=") : .app($0)) }
        }
        return found
    }

    /// The one a click takes: the one picked last, until then the terminal from the settings.
    static func preferred(in installed: [FolderOpener], last: String? = UserDefaults.standard.string(forKey: lastKey), terminal: String) -> FolderOpener? {
        [last, terminal, systemTerminal].lazy.compactMap { id in installed.first { $0.id == id } }.first ?? installed.first
    }

    /// Remembered for the next time.
    func becomeLast() { UserDefaults.standard.set(id, forKey: Self.lastKey) }

    /// The button, with all of them in its menu and `more` after them. Nil when there is nothing to open a folder with.
    static func action(for installed: [FolderOpener], first: FolderOpener?, isFolder: Bool, more: ActionDescriptor? = nil) -> ActionDescriptor? {
        func action(_ opener: FolderOpener, icon: String) -> ActionDescriptor {
            ActionDescriptor(
                id: prefix + opener.id,
                title: isFolder ? L("Open in \(opener.name)", "用 \(opener.name) 打开") : L("Open Folder in \(opener.name)", "用 \(opener.name) 打开所在文件夹"),
                icon: .kubai(icon),
                category: .folderMenu,
                supportedKinds: [.text],
                isContextualSpecial: true
            )
        }
        guard let first else { return nil }
        var button = action(first, icon: "folder-open")
        button.hasSubmenu = true
        button.children = installed.map { opener in
            if case .cli = opener.way { return action(opener, icon: "terminal") }
            return action(opener, icon: terminals.contains { $0.id == opener.id } ? "terminal" : "app-window")
        } + [more].compactMap { $0 }
        return button
    }

    /// `link` with the whole path after it, whatever is in it.
    static func url(_ link: String, folder: URL) -> URL? {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return folder.path.addingPercentEncoding(withAllowedCharacters: plain).flatMap { URL(string: link + $0) }
    }

    @MainActor
    func open(_ folder: URL, terminal: String) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return Self.fail(L("This folder is no longer there", "这个文件夹已经不在了"))
        }
        switch way {
        case .app(let app):
            NSWorkspace.shared.open([folder], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                guard let message = error?.localizedDescription else { return }
                Task { @MainActor in Self.fail(message) }
            }
        case .link(let link):
            guard let url = Self.url(link, folder: folder), NSWorkspace.shared.open(url) else {
                return Self.fail(L("\(name) did not open", "无法打开 \(name)"))
            }
        case .cli(let tool):
            do {
                try CLIAIRunner.startInTerminal(tool, in: folder, preferredTerminalBundleID: terminal)
            } catch {
                Self.fail(error.localizedDescription)
            }
        }
    }

    @MainActor
    private static func fail(_ message: String) {
        ToastHUDController.shared.show(message: message, symbol: "exclamationmark.triangle", tint: .orange, duration: 3.2)
    }
}
