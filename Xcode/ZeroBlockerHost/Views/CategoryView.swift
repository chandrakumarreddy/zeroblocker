import Accessibility
import SwiftUI

struct CategoryView: View {
    @Environment(AppModel.self) private var model
    @State private var report: RuleReport?
    @State private var isVerifying = false
    let category: Category

    var body: some View {
        @Bindable var model = model
        CardForm {
            Section {
                Toggle(isOn: $model.preferences.categories.contains(category)) {
                    Text(category.toggleTitle)
                    Text(model.hasCounts ? "\(model.count(category).formatted()) rules" : "Loading rules")
                }
            } footer: {
                Text(category == .ads ? "These filters work only in Safari." : category.summary)
            }
            if category == .ads {
                Section {
                    Toggle(isOn: $model.preferences.blocksYouTubeAds) {
                        Text("Block Ads on YouTube")
                        Text("Needs the ZeroBlocker web extension")
                    }
                    Toggle(isOn: $model.preferences.blocksXAds) {
                        Text("Block Ads on X")
                        Text("Needs the ZeroBlocker web extension")
                    }
                    NavigationLink {
                        RegionalListsView()
                    } label: {
                        LabeledContent("Regional Filters", value: regionalStatus)
                    }
                }
                .disabled(!model.preferences.categories.contains(.ads))
            }
            if category.subcategories.count > 1 {
                Section("Subcategories") {
                    ForEach(category.subcategories.filter { $0 != .regionalAds }) { subcategory in
                        Toggle(isOn: $model.preferences.subcategories.contains(subcategory)) {
                            Text(subcategory.name)
                            Text(detail(for: subcategory))
                        }
                    }
                }
                .disabled(!model.preferences.categories.contains(category))
            }
            Section {
                Button("Verify filters") {
                    Task { await verify() }
                }
                .disabled(isVerifying || model.activity != nil)
                if let report {
                    ForEach(report.checks) { RuleCheckRow(check: $0) }
                }
            } footer: {
                if isVerifying {
                    Text("Checking the saved rules")
                } else if let report {
                    Text(summary(of: report))
                }
            }
        }
        .navigationTitle(category.name)
        .onChange(of: model.preferences) { report = nil }
        .onChange(of: model.lastUpdate) { report = nil }
    }

    private var regionalStatus: String {
        guard model.preferences.subcategories.contains(.regionalAds) else { return "Off" }
        let count = model.sources(for: model.preferences).count { $0.subcategory == .regionalAds }
        return "\(count) on"
    }

    private func detail(for subcategory: Subcategory) -> String {
        guard model.preferences.subcategories.contains(subcategory) else { return "Off" }
        guard model.hasCounts else { return "Loading rules" }
        let count = model.count(subcategory)
        return count == 0 ? "No rules yet" : "\(count.formatted()) rules"
    }

    private func summary(of report: RuleReport) -> String {
        "\(report.verdict.rawValue). Rules checked: \(report.ruleCount.formatted())."
    }

    private func verify() async {
        isVerifying = true
        defer { isVerifying = false }
        report = nil
        let preferences = model.preferences
        let lastUpdate = model.lastUpdate
        let result = await RuleChecker.check(category, in: SharedStore(), whitelist: preferences.whitelist(for: category.blockers[0]))
        guard preferences == model.preferences, lastUpdate == model.lastUpdate else { return }
        report = result
        AccessibilityNotification.Announcement(summary(of: result)).post()
    }
}

private struct RuleCheckRow: View {
    let check: RuleCheck

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text(check.kind.title)
                Text("\(status). \(check.detail)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
    }

    private var status: String {
        switch check.outcome {
        case .proved: "Proved"
        case .violated: "Violated"
        case .unproved: "Not proved"
        }
    }

    private var symbol: String {
        switch check.outcome {
        case .proved: "checkmark.circle"
        case .violated: "xmark.octagon"
        case .unproved: "questionmark.circle"
        }
    }

    private var color: Color {
        switch check.outcome {
        case .proved: .green
        case .violated: .red
        case .unproved: .orange
        }
    }
}
