import SwiftUI
import UserNotifications

struct ContentView: View {
    private var model = Model.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 230, ideal: 270, max: 380)
        } detail: {
            if model.selection == "study" { StudyPage() } else if model.selection == "stats" { StatisticsPage() } else if let key = model.selection, !key.isEmpty { PRPage(key: key).id(key) } else { InboxPage() }
        }
        .frame(minWidth: 1000, minHeight: 520)
        .overlay(alignment: .top) {
            if model.searching {
                ZStack(alignment: .top) {
                    Color.black.opacity(0.08).ignoresSafeArea().contentShape(.rect).onTapGesture { model.searching = false }.accessibilityHidden(true)
                    Palette().padding(.top, 90)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: model.searching)
        .tint(.pencil)
        .onAppear { model.openWindow = { openWindow(id: "main"); NSApp.activate() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if let at = model.refreshedAt, at.timeIntervalSinceNow < -60 { Task { await model.refresh() } }
        }
    }
}

struct ReviewCommands: Commands {
    @AppStorage("inspector") private var inspector = true
    private var review: Review? { Model.shared.selection.flatMap { Model.shared.runs(of: $0).first } }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("새 리뷰") { Model.shared.selection = ""; Model.shared.composing += 1 }.keyboardShortcut("n")
            Button("빠른 열기") { Model.shared.openWindow(); Model.shared.searching.toggle() }.keyboardShortcut("k")
            Button("공부 노트") { Model.shared.note = nil; Model.shared.selection = "study" }.keyboardShortcut("l")
            Button("통계") { Model.shared.selection = "stats" }.keyboardShortcut("t")
        }
        CommandGroup(replacing: .sidebar) {
            Button("새로고침") { Task { await Model.shared.refresh() } }.keyboardShortcut("r")
            Divider()
            Button("사이드바 보기 또는 가리기") { NSApp.sendAction(#selector(NSSplitViewController.toggleSidebar), to: nil, from: nil) }
                .keyboardShortcut("s", modifiers: [.command, .control])
            Button(inspector ? "정보 가리기" : "정보 보기") { inspector.toggle() }.keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
        }
        // Always on, and checked when pressed: menu items do not follow the model, so .disabled would go stale.
        CommandMenu("리뷰") {
            Button("다시 리뷰") { if let review { Model.shared.again(review) } }.keyboardShortcut(.return)
            Button("GitHub에서 열기") { if let review { NSWorkspace.shared.open(review.url) } }.keyboardShortcut("o")
            Divider()
            Button("멈추기") { let all = Model.shared.active; (all.first { $0.id == Model.shared.selection } ?? (all.count == 1 ? all[0] : nil))?.stop() }.keyboardShortcut(".")
        }
        CommandGroup(replacing: .help) {}
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: Setting.defaults)
        Setting.applyAppearance()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = Model.shared
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        Task { await Model.shared.live() }
    }

    // A running review goes on without the window, and so does the app while it has a place in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        Model.shared.active.isEmpty && Model.shared.posting.isEmpty && !UserDefaults.standard.bool(forKey: Setting.menuBar)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let model = Model.shared
        if model.active.contains(where: { $0.stage != .post }) {
            let alert = NSAlert()
            alert.messageText = String(localized: "리뷰가 진행 중입니다")
            alert.informativeText = String(localized: "지금 종료하면 리뷰를 멈추고 GitHub에 아무것도 게시하지 않습니다.")
            alert.addButton(withTitle: String(localized: "계속 리뷰"))
            alert.addButton(withTitle: String(localized: "멈추고 종료"))
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        model.quitting = true
        guard model.active.isEmpty, model.posting.isEmpty else {
            model.active.forEach { $0.stop() }  // one that is being posted goes on: its record only arrives when it is through
            return .terminateLater
        }
        Study.shared.stopAll()
        Store.shared.flush()
        return .terminateNow
    }
}

/// The menu bar: what waits, and what runs.
private struct Tray: View {
    private var model = Model.shared
    var body: some View {
        ForEach(model.active) { run in Button("리뷰 중: \(run.title.isEmpty ? run.id : run.title)") { open(run.id) } }
        if !model.active.isEmpty { Divider() }
        if !model.drafts.isEmpty {
            Section("게시를 기다리는 초안") { ForEach(model.drafts.values.sorted { $0.at > $1.at }) { d in Button("\(d.title)  #\(String(d.pr))") { open(d.key) } } }
        }
        Section(model.requests.isEmpty ? "기다리는 PR이 없습니다" : "리뷰 요청") {
            ForEach(model.requests.prefix(12)) { r in
                Menu("\(r.title)  #\(String(r.pr))") {
                    Button("리뷰 시작") { model.start(repo: r.repo, pr: r.pr, title: r.title, author: r.author); open(r.id) }
                    Button("GitHub에서 열기") { NSWorkspace.shared.open(r.url) }
                }
            }
        }
        Divider()
        if !Study.shared.due.isEmpty { Button("복습할 노트 \(Study.shared.due.count)개") { model.note = nil; open("study") } }
        Button("PR Review 열기") { model.openWindow() }
        if !model.newVersion.isEmpty { Button("\(model.newVersion) 설치하고 다시 열기") { Task { _ = await model.installUpdate() } } }
        SettingsLink { Text("설정…") }
        Divider()
        Button("종료") { NSApp.terminate(nil) }
    }
    private func open(_ page: String) { model.selection = page; model.openWindow() }
}

@main struct PRReviewApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @AppStorage(Setting.menuBar) private var menuBar = true

    var body: some Scene {
        Window("PR Review", id: "main") { ContentView() }
            .defaultSize(width: 1180, height: 760)
            .commands { ReviewCommands() }
        Settings { SettingsView() }
        MenuBarExtra(isInserted: $menuBar) { Tray() } label: {
            Image(systemName: Model.shared.active.isEmpty ? "pencil.line" : "pencil.and.outline").accessibilityLabel("PR Review")
            if !Model.shared.requests.isEmpty { Text(verbatim: String(Model.shared.requests.count)) }
        }
    }
}
