import SwiftUI

enum Panel: Hashable {
    case category(Category)
    case customRules
    case settings
}

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var column = NavigationSplitViewColumn.sidebar

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            FilterList(selection: model.panel) {
                model.panel = $0
                column = .detail
            }
            .navigationSplitViewColumnWidth(min: 290, ideal: 330, max: 400)
        } detail: {
            NavigationStack {
                switch model.panel {
                case let .category(category): CategoryView(category: category)
                case .customRules: CustomRulesView()
                case .settings: SettingsView()
                }
            }
            .id(model.panel)
        }
        .navigationSplitViewStyle(.balanced)
    }
}

private struct FilterList: View {
    @Environment(AppModel.self) private var model
    #if !os(macOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    let selection: Panel
    let open: (Panel) -> Void

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(spacing: 10) {
                Toggle("Protection", isOn: $model.preferences.isProtectionOn)
                    .toggleStyle(.switch)
                    .font(.headline)
                    .padding(14)
                    .card()
                warnings
                Group {
                    ForEach(Category.allCases) { category in
                        FilterCard(
                            title: category.name,
                            summary: summary(of: category),
                            symbol: category.symbol,
                            color: category.color,
                            isOn: $model.preferences.categories.contains(category),
                            isSelected: isSelected(.category(category))
                        ) { open(.category(category)) }
                    }
                    FilterCard(
                        title: "Custom Rules",
                        summary: "Add your own rules and choose sites to leave alone.",
                        symbol: "slider.horizontal.3",
                        color: .teal,
                        isOn: $model.preferences.usesCustomRules,
                        isSelected: isSelected(.customRules)
                    ) { open(.customRules) }
                }
                .disabled(!model.preferences.isProtectionOn)
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(4)
            }
            .padding()
        }
        .pageBackground()
        .navigationTitle("Filters")
        .toolbar {
            Button("Settings", systemImage: "gearshape") { open(.settings) }
        }
    }

    @ViewBuilder private var warnings: some View {
        if !model.isShared {
            Label(
                "This build isn't signed with a team, so Safari uses only its test rules. See the signing guide.",
                systemImage: "exclamationmark.triangle"
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .card()
        }
        if !model.disabledBlockers.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label(
                    "Off in Safari: \(model.disabledBlockers.map(\.name).formatted())",
                    systemImage: "exclamationmark.triangle"
                )
                OpenSafariSettingsButton()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .card()
        }
    }

    private var status: String {
        if let activity = model.activity { return activity.text }
        #if os(macOS)
        let schedule = "Filters update once a day while ZeroBlocker is running."
        #else
        let schedule = "Filters update in the background about once a day."
        #endif
        guard let date = model.lastUpdate else { return schedule }
        return "\(schedule) Last update: \(date.formatted(date: .long, time: .omitted))."
    }

    private func isSelected(_ panel: Panel) -> Bool {
        #if os(macOS)
        selection == panel
        #else
        sizeClass == .regular && selection == panel
        #endif
    }

    private func summary(of category: Category) -> String {
        guard model.hasCounts else { return category.summary }
        return "\(category.summary) \(model.count(category).formatted()) rules."
    }
}

private struct FilterCard: View {
    let title: String
    let summary: String
    let symbol: String
    let color: Color
    @Binding var isOn: Bool
    let isSelected: Bool
    let open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 6) {
                    Label {
                        Text(title).font(.headline)
                    } icon: {
                        Image(systemName: symbol).foregroundStyle(color)
                    }
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
            Image(systemName: "chevron.right")
                .font(.footnote.bold())
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(14)
        .contentShape(.rect)
        .onTapGesture(perform: open)
        .card(isSelected: isSelected)
    }
}

extension Category {
    var summary: String {
        switch self {
        case .ads: "Banners, video ads, and pop-ups."
        case .privacy: "Trackers, analytics, and social widgets."
        case .annoyances: "Cookie notices, chat bubbles, and page pop-ups."
        case .adult: "Websites with adult content."
        }
    }

    var color: Color {
        switch self {
        case .ads: .orange
        case .privacy: .green
        case .annoyances: .yellow
        case .adult: .pink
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
