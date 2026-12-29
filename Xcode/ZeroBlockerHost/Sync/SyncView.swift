import SwiftUI

struct SyncView: View {
    @Environment(CloudSync.self) private var sync
    @State private var confirmsReplacement = false

    var body: some View {
        Form {
            Section {
                Toggle("Sync with iCloud", isOn: Binding(
                    get: { sync.isOn },
                    set: { isOn in
                        if isOn { Task { await sync.turnOn() } } else { sync.turnOff() }
                    }
                ))
                .disabled(!sync.isAvailable)
                if sync.isOn {
                    Button("Sync Now") { Task { await sync.sync() } }
                        .disabled(sync.status == .syncing)
                }
            } footer: {
                Text(sync.status.text)
            }
            if sync.status == .accountChanged {
                Section {
                    Button("Sync with This Account") { Task { await sync.useCurrentAccount() } }
                } footer: {
                    Text("Settings on this device will be combined with the settings in the new account.")
                }
            }
            if sync.status == .unreadable {
                Section {
                    Button("Replace iCloud Copy", role: .destructive) { confirmsReplacement = true }
                } footer: {
                    Text("Saves this device's settings to iCloud in place of the copy that can't be read.")
                }
            }
            Section {
            } footer: {
                Text("""
                Custom rules, the whitelist, and category choices are kept in your private iCloud storage. \
                The main protection switch stays separate on each device.
                """)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("iCloud Sync")
        .confirmationDialog("Replace the settings in iCloud?", isPresented: $confirmsReplacement) {
            Button("Replace", role: .destructive) { Task { await sync.replaceCloudCopy() } }
        }
    }
}
