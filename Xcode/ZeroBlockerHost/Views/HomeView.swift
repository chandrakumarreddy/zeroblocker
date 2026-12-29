import SwiftUI

enum Panel: Hashable {
    case home
    case category(Category)
    case customRules
    case whitelist
    case settings
}

struct HomeView: View {
    @Environment(AppModel.self) private var model
    #if !os(macOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var path: [Panel] = []
    #endif

    var body: some View {
        #if os(macOS)
        split
        #else
        if sizeClass == .compact {
            NavigationStack(path: $path) {
                HomePanel { path = [$0] }
                    .navigationDestination(for: Panel.self) { PanelView(panel: $0) }
                    .toolbar {
                        Button("Settings", systemImage: "gearshape") { path = [.settings] }
                    }
            }
        } else {
            split
        }
        #endif
    }

    private var split: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            NavigationStack { PanelView(panel: model.panel) }
                .id(model.panel)
        }
    }
}

private struct PanelView: View {
    @Environment(AppModel.self) private var model
    let panel: Panel

    var body: some View {
        switch panel {
        case .home: HomePanel { model.panel = $0 }
        case let .category(category): CategoryView(category: category)
        case .customRules: CustomRulesView()
        case .whitelist: WhitelistView()
        case .settings: SettingsView()
        }
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List(selection: Binding<Panel?>(
            get: { model.panel },
            set: { if let panel = $0 { model.panel = panel } }
        )) {
            row("Home", "house", .home)
            Section {
                ForEach(Category.allCases) { category in
                    row(
                        category.name,
                        category.symbol,
                        .category(category),
                        isOn: model.preferences.categories.contains(category)
                    )
                }
                row("Custom Rules", "slider.horizontal.3", .customRules, isOn: model.preferences.usesCustomRules)
            }
            Section {
                row("Whitelist", "globe", .whitelist)
                row("Settings", "gearshape", .settings)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack(spacing: 10) {
                Logo(size: 32, isOn: model.preferences.isProtectionOn)
                Text("ZeroBlocker").font(.headline)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        #if os(macOS)
        .toolbar(removing: .sidebarToggle)
        #endif
    }

    private func row(_ title: String, _ symbol: String, _ panel: Panel, isOn: Bool? = nil) -> some View {
        HStack {
            Label(title, systemImage: symbol)
            Spacer()
            if let isOn {
                Text(isOn && model.preferences.isProtectionOn ? "On" : "Off").foregroundStyle(.secondary)
            }
        }
        .tag(panel)
    }
}

private struct HomePanel: View {
    @Environment(AppModel.self) private var model
    let open: (Panel) -> Void

    var body: some View {
        @Bindable var model = model
        CardForm {
            #if os(macOS)
            Section {} header: {
                hero
                    .padding(20)
                    .background(heroColor, in: .rect(cornerRadius: 12))
            }
            #else
            Section {
                hero
                    .padding(.vertical, 12)
                    .listRowBackground(heroColor)
            }
            #endif
            warnings
            Section("What to block") {
                ForEach(Category.allCases) { category in
                    FilterRow(
                        title: category.name,
                        summary: category.summary,
                        symbol: category.symbol,
                        isOn: $model.preferences.categories.contains(category)
                    ) { open(.category(category)) }
                }
                FilterRow(
                    title: "Custom Rules",
                    summary: "Your own rules, and sites to leave alone.",
                    symbol: "slider.horizontal.3",
                    isOn: $model.preferences.usesCustomRules
                ) { open(.customRules) }
            }
            .disabled(!model.preferences.isProtectionOn)
            Section {
                LabeledContent {
                    Button("Update Now") {
                        Task { await model.updateLists(force: true) }
                    }
                    .disabled(model.activity != nil)
                } label: {
                    Text("Filter lists")
                    Text(status)
                }
            }
        }
        .navigationTitle("Home")
    }

    private var hero: some View {
        @Bindable var model = model
        let isOn = model.preferences.isProtectionOn
        return HStack(spacing: 16) {
            LogoMark(hasSlash: isOn)
                .stroke(style: LogoMark.style(for: 64))
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(isOn ? "Protection is on" : "Protection is off").font(.title.bold())
                Text(headline).font(.body)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Toggle("Protection", isOn: $model.preferences.isProtectionOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.large)
                .tint(.white.opacity(0.4))
        }
        .foregroundStyle(.white)
    }

    private var heroColor: Color {
        model.preferences.isProtectionOn ? .brand : Color(white: 0.35)
    }

    @ViewBuilder private var warnings: some View {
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
                #if os(macOS)
                LabeledContent {
                    OpenSafariSettingsButton()
                } label: {
                    Label("Some extensions are off in Safari", systemImage: "exclamationmark.triangle")
                    Text(model.disabledBlockers.map(\.name).formatted())
                }
                #else
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Some extensions are off in Safari")
                        Text(model.disabledBlockers.map(\.name).formatted())
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        OpenSafariSettingsButton()
                            .padding(.top, 4)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                #endif
            }
        }
    }

    private var headline: String {
        guard model.preferences.isProtectionOn else { return "Ads and trackers are not blocked in Safari." }
        guard model.hasCounts else { return "Blocking ads and trackers in Safari." }
        let count = Category.allCases.reduce(0) { $0 + model.count($1) }
        return "\(count.formatted()) rules are working in Safari."
    }

    private var status: String {
        if let activity = model.activity { return activity.text }
        guard let date = model.lastUpdate else { return "Updated about once a day" }
        return "Updated \(date.formatted(date: .abbreviated, time: .shortened))"
    }
}

private struct FilterRow: View {
    let title: String
    let summary: String
    let symbol: String
    @Binding var isOn: Bool
    let open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(systemName: symbol)
                        .font(.title3)
                        .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                        Text(summary).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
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
}

extension Binding {
    func contains<Element: Hashable & Sendable>(_ element: Element) -> Binding<Bool> where Value == Set<Element> {
        Binding<Bool>(
            get: { wrappedValue.contains(element) },
            set: { if $0 { wrappedValue.insert(element) } else { wrappedValue.remove(element) } }
        )
    }
}
