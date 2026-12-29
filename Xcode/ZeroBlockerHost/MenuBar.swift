#if os(macOS)
import AppKit
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let windowID = "main"

    var model: AppModel?
    var openWindow: (() -> Void)? {
        didSet {
            guard isWindowRequested else { return }
            showWindow()
        }
    }

    private var isWindowRequested = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = Updater.shared
        let event = NSAppleEventManager.shared().currentAppleEvent
        let isLoginItem = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !isLoginItem { showWindow() }
        Task {
            while true {
                await model?.refresh()
                try? await Task.sleep(for: .seconds(3600))
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        showWindow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func showWindow() {
        guard let openWindow else {
            isWindowRequested = true
            return
        }
        isWindowRequested = false
        openWindow()
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct MenuBarIcon: View {
    @Environment(\.openWindow) private var openWindow
    let model: AppModel
    let delegate: AppDelegate

    var body: some View {
        Image(nsImage: .menuBarLogo(isOn: model.preferences.isProtectionOn))
            .accessibilityLabel(model.preferences.isProtectionOn ? "ZeroBlocker, on" : "ZeroBlocker, off")
            .onAppear { delegate.openWindow = { openWindow(id: AppDelegate.windowID) } }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
                model.reloadPreferences()
            }
    }
}

struct MenuBarMenu: View {
    let model: AppModel
    let delegate: AppDelegate

    var body: some View {
        Toggle("Block Ads and Trackers", isOn: Binding(
            get: { model.preferences.isProtectionOn },
            set: {
                model.reloadPreferences()
                model.preferences.isProtectionOn = $0
            }
        ))
        Divider()
        ForEach(Category.allCases) { category in
            Toggle(category.name, systemImage: category.symbol, isOn: Binding(
                get: { model.preferences.categories.contains(category) },
                set: { isOn in
                    model.reloadPreferences()
                    if isOn {
                        model.preferences.categories.insert(category)
                    } else {
                        model.preferences.categories.remove(category)
                    }
                }
            ))
        }
        .disabled(!model.preferences.isProtectionOn)
        Divider()
        Text(status)
        Button("Update Filter Lists") {
            Task { await model.updateLists(force: true) }
        }
        .disabled(model.activity != nil)
        Divider()
        Button("Open ZeroBlocker") { delegate.showWindow() }
        Button("Settings…") {
            model.panel = .settings
            delegate.showWindow()
        }
        .keyboardShortcut(",")
        Divider()
        Button("Quit ZeroBlocker") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var status: String {
        if let activity = model.activity { return activity.text }
        if !model.disabledBlockers.isEmpty { return "Some extensions are off in Safari" }
        guard let date = model.lastUpdate else { return "Filter lists not loaded yet" }
        return "Updated \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

struct LoginItemToggle: View {
    @Environment(AppModel.self) private var model
    @State private var isOn = SMAppService.mainApp.status == .enabled

    var body: some View {
        Toggle("Open at login", isOn: Binding(
            get: { isOn },
            set: { wanted in
                do {
                    if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                } catch {
                    model.message = "The login setting could not be changed. \(error.localizedDescription)"
                }
                isOn = SMAppService.mainApp.status == .enabled
                if wanted, SMAppService.mainApp.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        ))
        .onAppear { isOn = SMAppService.mainApp.status == .enabled }
    }
}
#endif
