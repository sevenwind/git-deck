import SwiftUI
import AppKit

extension NSWindow {
    /// Главное окно GitDeck (не окно настроек и не служебные окна).
    var isGitDeckMain: Bool { canBecomeMain && title == "GitDeck" }
}

extension NSApplication {
    /// Надёжно выводит приложение и главное окно вперёд, в том числе сразу после смены activation policy.
    func bringToFront() {
        activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            for w in self.windows where w.isGitDeckMain {
                if w.isMiniaturized { w.deminiaturize(nil) }
                w.makeKeyAndOrderFront(nil)
                w.orderFrontRegardless()
            }
            NSRunningApplication.current.activate(options: [.activateAllWindows])
        }
    }
}

/// Клик по иконке в Dock: вернуть свёрнутое или закрытое окно.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Открывает главное окно заново, когда оно было закрыто (задаётся из GitDeckApp).
    var openMainWindow: (() -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard sender.windows.contains(where: { $0.isGitDeckMain }) else {
            openMainWindow?()
            sender.bringToFront()
            return false
        }
        sender.bringToFront()
        return false
    }
}

@main
struct GitDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()
    @StateObject private var updater = Updater()
    @AppStorage("menuBarMode") private var menuBarMode = false
    @Environment(\.openWindow) private var openWindow

    /// В режиме строки меню приложение скрывается из Dock и Cmd+Tab (.accessory).
    private func applyActivationPolicy() {
        // Смена policy не должна прятать окна: запоминаем видимые и возвращаем их после переключения.
        let visible = NSApp.windows.filter { $0.isVisible }
        let key = NSApp.keyWindow
        NSApp.setActivationPolicy(menuBarMode ? .accessory : .regular)
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            visible.forEach { $0.orderFrontRegardless() }
            key?.makeKeyAndOrderFront(nil)
        }
    }

    private func showMainWindow() {
        if let w = NSApp.windows.first(where: { $0.isGitDeckMain }) {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: "main")
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        let _ = store.lang   // меню и строка меню перестраиваются при смене языка
        Window("GitDeck", id: "main") {
            ContentView()
                .environment(\.locale, store.lang.locale)
                .id(store.lang)
                .environmentObject(store)
                .environmentObject(updater)
                .frame(minWidth: 1000, minHeight: 640)
                .onAppear {
                    updater.startAutoCheck()
                    appDelegate.openMainWindow = { openWindow(id: "main") }
                    applyActivationPolicy()
                }
                .onChange(of: menuBarMode) { applyActivationPolicy() }
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(after: .appInfo) {
                Button(updater.availableVersion.map { L("Доступна версия %@ — установить…", $0) } ?? L("Проверить обновления…")) {
                    Task { await updater.promptInstall() }
                }
                .disabled(updater.phase != .idle)
            }
            CommandGroup(after: .newItem) {
                Button(L("Добавить рабочую область…")) { store.addWorkspace() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Button(L("Открыть репозиторий…")) { store.openRepository() }
                    .keyboardShortcut("o", modifiers: .command)
                Button(L("Клонировать…")) { store.showClone = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
            }
            CommandMenu(L("Репозиторий")) {
                Button(L("Обновить")) { store.refreshCurrent() }
                    .keyboardShortcut("r", modifiers: .command)
                Button(L("Пересканировать рабочие области")) { store.rescan() }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                Button(L("Открыть в редакторе")) { if let p = store.selected { store.openInEditor(at: p) } }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(store.selected == nil)
                Button(L("Открыть в Terminal")) { if let p = store.selected { store.openTerminal(at: p) } }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                    .disabled(store.selected == nil)
            }
        }
        MenuBarExtra(isInserted: $menuBarMode) {
            Button(L("Показать GitDeck")) { showMainWindow() }
            Divider()
            Button(updater.availableVersion.map { L("Доступна версия %@ — установить…", $0) } ?? L("Проверить обновления…")) {
                Task { await updater.promptInstall() }
            }
            .disabled(updater.phase != .idle)
            SettingsLink { Text(L("Настройки…")) }
            Divider()
            Button(L("Выйти из GitDeck")) { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(systemName: updater.availableVersion == nil ? "arrow.triangle.branch" : "arrow.down.circle.fill")
        }
        Settings { SettingsView().environmentObject(store).environmentObject(updater).id(store.lang) }
    }
}

struct SettingsView: View {
    @AppStorage("terminalApp") private var terminalApp = "Terminal"
    @AppStorage("editorApp") private var editorApp = "Visual Studio Code"
    @AppStorage("disableHusky") private var disableHusky = false
    @AppStorage("scanDepth") private var scanDepth = 5
    @AppStorage("menuBarMode") private var menuBarMode = false
    @AppStorage("syntaxTheme") private var syntaxTheme = SyntaxTheme.system.id
    @AppStorage("updateRepo") private var updateRepo = Updater.defaultRepo
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var updater: Updater

    var body: some View {
        Form {
            Picker("Язык / Language", selection: $store.lang) {
                ForEach(AppLang.allCases) { Text($0.title).tag($0) }
            }
            Picker("Цветовая схема кода", selection: $syntaxTheme) {
                ForEach(SyntaxTheme.all) { Text($0.title).tag($0.id) }
            }
            ThemePreview(theme: SyntaxTheme.byID(syntaxTheme))
            TextField("Редактор (имя приложения)", text: $editorApp, prompt: Text("Visual Studio Code, Cursor, Zed…"))
            TextField("Терминал (имя приложения)", text: $terminalApp, prompt: Text("Terminal, iTerm, Warp…"))
            LabeledContent("Папка для клонирования") {
                Text((store.projectsFolder as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1).truncationMode(.middle).help(store.projectsFolder)
                Button("Выбрать…") { if let p = store.pickFolder(L("Папка для клонирования")) { store.projectsFolder = p } }
            }
            Stepper("Глубина поиска репозиториев: \(scanDepth)", value: $scanDepth, in: 1...10)
            Toggle("Отключить Husky (HUSKY=0) для операций из приложения", isOn: $disableHusky)
            Toggle("Показывать в строке меню вместо Dock", isOn: $menuBarMode)
            Button("Пересканировать рабочие области") { store.rescan() }
            Section("Обновления") {
                TextField("Репозиторий GitHub", text: $updateRepo, prompt: Text(Updater.defaultRepo))
                HStack {
                    Button("Проверить обновления") { Task { await updater.checkInteractive() } }
                        .disabled(updater.phase != .idle)
                    Text("Версия \(updater.currentVersion)").foregroundStyle(.secondary)
                    if updater.phase != .idle { ProgressView().controlSize(.small) }
                }
                if !updater.status.isEmpty { Text(updater.status).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(20)
        .frame(width: 480)
        .environment(\.locale, store.lang.locale)
    }
}
