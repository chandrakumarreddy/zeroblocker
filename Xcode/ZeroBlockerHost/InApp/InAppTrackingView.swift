#if os(iOS)
@preconcurrency import NetworkExtension
import SwiftUI

struct InAppTrackingView: View {
    let lists: [InAppListOption]
    let load: (InAppListOption) async throws -> Data

    @State private var controller = InAppFilterController.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Form {
            if controller.isAvailable {
                filter
                list
                pause
                activity
            } else {
                Section {
                    Label(unavailableReason, systemImage: "exclamationmark.triangle")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("In-App Tracking")
        .task(id: scenePhase) {
            if scenePhase == .active { await controller.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { _ in
            controller.updateStatus()
        }
        .alert("In-App Tracking", isPresented: Binding(
            get: { controller.message != nil },
            set: { if !$0 { controller.message = nil } }
        )) {
        } message: {
            Text(controller.message ?? "")
        }
    }

    private var filter: some View {
        Section {
            Toggle("Block Trackers in Apps", isOn: Binding(
                get: { controller.isOn },
                set: { isOn in Task { await controller.setOn(isOn) } }
            ))
            .disabled(controller.isBusy || controller.state.list == nil && !controller.isOn)
            LabeledContent("Status", value: status)
            LabeledContent("Mode", value: "DNS")
        } footer: {
            Text(
                """
                iOS asks to add a VPN configuration the first time you turn this on. It stays on this device: \
                blocked names are answered here, and all others go unencrypted to your network's own DNS server. \
                iOS allows one VPN at a time, so this can't run with another VPN.
                """
            )
        }
    }

    private var list: some View {
        Section {
            Picker("Domain list", selection: Binding(
                get: { controller.state.list?.id },
                set: { id in
                    guard let option = lists.first(where: { $0.id == id }) else { return }
                    Task { await controller.choose(option, load: load) }
                }
            )) {
                Text("None").tag(String?.none)
                ForEach(lists) { Text($0.name).tag(Optional($0.id)) }
            }
            .disabled(controller.isBusy)
            if let list = controller.state.list {
                LabeledContent("Blocked domains", value: list.count, format: .number)
                LabeledContent("Updated") {
                    Text(list.updated, format: .relative(presentation: .named))
                }
            }
        } footer: {
            Text("Choosing a list downloads it from its publisher. These domains are not part of your Safari rule count.")
        }
    }

    private var pause: some View {
        Section("Pause") {
            if let date = controller.state.pausedUntil, date > .now {
                LabeledContent("Paused until") { Text(date, format: .dateTime.weekday().hour().minute()) }
                Button("Resume") {
                    Task { await controller.perform { try await controller.resume() } }
                }
            } else {
                Menu("Pause") {
                    Button("15 minutes") { pause(minutes: 15) }
                    Button("1 hour") { pause(minutes: 60) }
                    Button("8 hours") { pause(minutes: 480) }
                }
            }
            NavigationLink("Pause for an app") { PauseForAppView() }
        }
    }

    private var activity: some View {
        Section {
            if let activity = controller.activity, activity.total > 0 {
                LabeledContent("Blocked requests", value: activity.total, format: .number)
                NavigationLink("By tracker domain") { InAppActivityView(activity: activity) }
                Button("Clear Activity", role: .destructive) {
                    Task { await controller.clearActivity() }
                }
            } else {
                Text("Nothing blocked yet").foregroundStyle(.secondary)
            }
        } header: {
            Text("Trackers in Apps")
        } footer: {
            Text(
                """
                iOS doesn't tell ZeroBlocker which app made a request, so counts are shown for each tracker domain. \
                They are kept only on this device.
                """
            )
        }
    }

    private var unavailableReason: String {
        controller.isIncluded
            ? "This build has no App Group, so the in-app filter can't read its domain list. See the signing guide."
            : "This build doesn't include the in-app filter. It needs a paid Apple Developer account to sign."
    }

    private var status: String {
        switch controller.status {
        case .connected: controller.state.isPaused(at: .now) ? "Paused" : "On"
        case .connecting, .reasserting: "Connecting"
        case .disconnecting: "Turning off"
        default: "Off"
        }
    }

    private func pause(minutes: Int) {
        Task { await controller.perform { try await controller.pause(minutes: minutes) } }
    }
}

private struct InAppActivityView: View {
    let activity: InAppActivity

    var body: some View {
        List {
            Section {
                ForEach(domains, id: \.key) { domain, count in
                    LabeledContent(domain, value: count, format: .number)
                }
            } footer: {
                Text("Since \(activity.since, format: .dateTime.day().month().year()). Rare domains drop off a full list.")
            }
        }
        .navigationTitle("By Tracker Domain")
    }

    private var domains: [(key: String, value: Int)] {
        activity.domains.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
    }
}

private struct PauseForAppView: View {
    private let steps = [
        "Open Shortcuts, tap Automation, then add a new automation.",
        "Choose App, pick the app, and select Is Opened. If iOS offers Run Immediately, select it.",
        "Add the Pause In-App Tracking action and set the minutes.",
        "Make a second automation for the same app with Is Closed and the Resume In-App Tracking action.",
    ]

    var body: some View {
        Form {
            Section {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    Label(step, systemImage: "\(index + 1).circle")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Step \(index + 1). \(step)")
                }
                Link("Open Shortcuts", destination: URL(string: "shortcuts://")!)
            } footer: {
                Text(
                    """
                    While paused, trackers are allowed in every app, not just the one you chose. \
                    Blocking starts again when the time is up, even if the second automation doesn't run.
                    """
                )
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Pause for an App")
    }
}
#endif
