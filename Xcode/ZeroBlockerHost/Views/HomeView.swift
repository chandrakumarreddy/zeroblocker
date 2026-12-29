import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var openCategory: Category?

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle("Protection", isOn: $model.preferences.isProtectionOn)
                    .font(.headline)
            }
            if !model.isShared {
                Section {
                    Label(
                        "This build isn't signed with a team, so Safari uses only its test rules. See the signing guide.",
                        systemImage: "exclamationmark.triangle"
                    )
                }
            }
            if !model.disabledBlockers.isEmpty {
                Section {
                    Label(
                        "Off in Safari: \(model.disabledBlockers.map(\.name).formatted())",
                        systemImage: "exclamationmark.triangle"
                    )
                    OpenSafariSettingsButton()
                }
            }
            Section {
                ForEach(Category.allCases) { category in
                    NavigationLink {
                        CategoryView(category: category)
                    } label: {
                        CategoryRow(category: category)
                    }
                    .accessibilityAction(named: "Open \(category.name)") { openCategory = category }
                }
            }
            .disabled(!model.preferences.isProtectionOn)
            Section {
                NavigationLink("Custom Rules") { CustomRulesView() }
            } footer: {
                if let activity = model.activity {
                    Text(activity.text)
                } else if let date = model.lastUpdate {
                    Text("Last update: \(date, format: .relative(presentation: .named))")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("ZeroBlocker")
        .navigationDestination(item: $openCategory) { CategoryView(category: $0) }
        .toolbar {
            NavigationLink {
                SettingsView()
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
        }
    }
}

private struct CategoryRow: View {
    @Environment(AppModel.self) private var model
    let category: Category

    var body: some View {
        @Bindable var model = model
        Toggle(isOn: $model.preferences.categories.contains(category)) {
            Label {
                VStack(alignment: .leading) {
                    Text(category.name)
                    Text(model.hasCounts ? "\(model.count(category)) rules" : "Loading rules")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: category.symbol)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension Binding {
    func contains<Element: Hashable & Sendable>(_ element: Element) -> Binding<Bool> where Value == Set<Element> {
        Binding<Bool>(
            get: { wrappedValue.contains(element) },
            set: { if $0 { wrappedValue.insert(element) } else { wrappedValue.remove(element) } }
        )
    }
}
