import AppKit
import HamsterometerKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let prefs = Preferences()
    private lazy var monitor = Monitor(prefs: prefs)
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var dashboardWindow: NSWindow?
    private var settingsWindow: NSWindow?

    private var actions: AppActions {
        AppActions(
            openDashboard: { [weak self] in self?.showDashboard() },
            openSettings: { [weak self] in self?.showSettings() },
            openActivityMonitor: {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            },
            quit: { NSApp.terminate(nil) }
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageOnly
        }
        popover.behavior = .transient
        popover.delegate = self

        monitor.onSample = { [weak self] in self?.refreshStatusItem() }
        refreshStatusItem()
        monitor.start()

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.monitor.persist() }
        }

        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "--appearance"), arguments.indices.contains(index + 1) {
            NSApp.appearance = NSAppearance(named: arguments[index + 1] == "dark" ? .darkAqua : .aqua)
        }
        if let index = arguments.firstIndex(of: "--snapshot") {
            let delay = arguments.indices.contains(index + 1) ? Double(arguments[index + 1]) ?? 20 : 20
            runSnapshots(after: delay)
        }
        if arguments.contains("--show-dashboard") { showDashboard() }
        if arguments.contains("--show-settings") { showSettings() }
        if arguments.contains("--show-popover") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.togglePopover() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.persist()
        monitor.writeWidgetSnapshot()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Opening the app again from Finder or Spotlight shows the dashboard.
        showDashboard()
        return false
    }

    // MARK: Status item

    private func refreshStatusItem() {
        statusItem.button?.image = MenuBarRenderer.image(for: monitor)
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        let controller = NSHostingController(rootView: PopoverView(actions: actions).environment(monitor))
        controller.sizingOptions = .preferredContentSize
        popover.contentViewController = controller
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        // Drop the view tree so nothing redraws while the popover is hidden.
        popover.contentViewController = nil
    }

    private func showMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Dashboard", action: #selector(menuDashboard), keyEquivalent: "d").target = self
        let session = monitor.activeSession == nil ? "Record Session" : "Stop Session"
        menu.addItem(withTitle: session, action: #selector(menuSession), keyEquivalent: "r").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Quit Hamsterometer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func menuDashboard() { showDashboard() }
    @objc private func menuSettings() { showSettings() }
    @objc private func menuSession() {
        if monitor.activeSession == nil { monitor.startSession() } else { monitor.stopSession() }
    }

    // MARK: Snapshots

    /// Captures the menu bar item, popover, dashboard and settings to PNGs in
    /// the app's storage folder after `delay` seconds of sampling.
    private func runSnapshots(after delay: Double) {
        let folder = Storage.directory.appendingPathComponent("Snapshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suffix = NSApp.appearance?.name == .darkAqua ? "-dark" : (NSApp.appearance == nil ? "" : "-light")
        func write(_ data: Data?, _ name: String) {
            let ext = name == "machine" ? "json" : "png"
            if let data { try? data.write(to: folder.appendingPathComponent("\(name)\(suffix).\(ext)")) }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        write(try? encoder.encode(monitor.machine), "machine")
        // Record a throwaway session over the capture so the Sessions card
        // is shown with real numbers; it is deleted again at the end.
        let recordSession = monitor.activeSession == nil
        if recordSession { monitor.startSession() }
        Task {
            try? await Task.sleep(for: .seconds(delay))
            if recordSession { monitor.stopSession() }
            let demoSession = recordSession ? monitor.sessions.first?.id : nil
            write(Snapshotter.menuBarPreview(MenuBarRenderer.image(for: monitor)), "menubar")
            togglePopover()
            try? await Task.sleep(for: .seconds(2))
            if let view = popover.contentViewController?.view { write(Snapshotter.capture(view), "popover") }
            popover.performClose(nil)
            write(await Snapshotter.render(DashboardContent(actions: actions, onSaveImage: nil).environment(monitor),
                                           width: 1180, appearance: NSApp.appearance), "dashboard")
            // The real window, after the process list has had time to fill.
            showDashboard()
            try? await Task.sleep(for: .seconds(5))
            if let view = dashboardWindow?.contentView { write(Snapshotter.capture(view), "dashboard-window") }
            dashboardWindow?.close()

            showSettings()
            try? await Task.sleep(for: .seconds(1))
            if let view = settingsWindow?.contentView { write(Snapshotter.capture(view), "settings") }
            settingsWindow?.close()

            monitor.writeWidgetSnapshot()
            if let snapshot = WidgetSnapshot.load() {
                write(await Snapshotter.render(WidgetGallery(snapshot: snapshot), width: 1000, appearance: NSApp.appearance), "widgets")
            }
            if let demoSession { monitor.deleteSession(demoSession) }
            try? "done".write(to: folder.appendingPathComponent("done\(suffix).txt"), atomically: true, encoding: .utf8)
        }
    }

    // MARK: Windows

    func showDashboard() {
        popover.performClose(nil)
        if dashboardWindow == nil {
            let controller = NSHostingController(rootView: DashboardView(actions: actions).environment(monitor))
            let window = NSWindow(contentViewController: controller)
            window.title = "Hamsterometer"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 1180, height: 900))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setFrameAutosaveName("Dashboard")
            if !window.setFrameUsingName("Dashboard") { window.center() }
            dashboardWindow = window
        }
        present(dashboardWindow)
    }

    func showSettings() {
        popover.performClose(nil)
        if settingsWindow == nil {
            let controller = NSHostingController(rootView: SettingsView().environment(monitor))
            controller.sizingOptions = .preferredContentSize
            let window = NSWindow(contentViewController: controller)
            window.title = "Hamsterometer Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        }
        present(settingsWindow)
    }

    private func present(_ window: NSWindow?) {
        // While a window is open the app behaves like a normal app (Dock icon,
        // Cmd-Tab); it goes back to living only in the menu bar afterwards.
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === dashboardWindow { dashboardWindow = nil }
        if window === settingsWindow { settingsWindow = nil }
        if dashboardWindow == nil, settingsWindow == nil {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
