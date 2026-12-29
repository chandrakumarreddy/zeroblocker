import SwiftUI

struct FilterUpdatesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let sources = model.sources(for: model.preferences)
        Form {
            Section {
                Button("Update Now") { Task { await model.updateLists(force: true) } }
                    .disabled(model.activity != nil || sources.isEmpty)
            } footer: {
                Text(model.activity?.text ?? "Lists are checked once a day while they are in use.")
            }
            Section("Lists in use") {
                ForEach(sources) { SourceRow(source: $0) }
            }
            Section {
                NavigationLink("Regional Lists") { RegionalListsView() }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Filter Updates")
    }
}

struct SourceRow: View {
    @Environment(AppModel.self) private var model
    let source: FilterSource

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Link(source.name, destination: source.homepage)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
            if let problem = model.failures[source.id] {
                Text(problem).font(.subheadline).foregroundStyle(.red)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        guard let date = model.statuses[source.id]?.lastChanged else { return "Not downloaded" }
        let rules = model.summary.sourceCounts[source.id] ?? 0
        let skipped = model.summary.droppedCounts[source.id] ?? 0
        let updated = date.formatted(date: .abbreviated, time: .shortened)
        return "\(rules.formatted()) rules, \(skipped.formatted()) skipped. Updated \(updated)"
    }
}

struct RegionalListsView: View {
    @Environment(AppModel.self) private var model

    private var regions: [String] {
        Set(FilterSource.catalogue.compactMap(\.region)).sorted()
    }

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle("Regional ads", isOn: $model.preferences.subcategories.contains(.regionalAds))
                Toggle("Regional trackers", isOn: $model.preferences.subcategories.contains(.regionalTrackers))
            }
            Section {
                ForEach(regions, id: \.self) { region in
                    Toggle(region, isOn: Binding(
                        get: { selected.contains(region) },
                        set: { isOn in
                            var regions = selected
                            if isOn { regions.insert(region) } else { regions.remove(region) }
                            model.preferences.regions = regions
                        }
                    ))
                }
            } header: {
                Text("Regions")
            } footer: {
                Text("Lists that match your device languages are chosen first.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Regional Lists")
    }

    private var selected: Set<String> {
        model.preferences.regions ?? model.defaultRegions
    }
}

struct TrackerCoverageView: View {
    @Environment(AppModel.self) private var model
    private let target = 50_000

    var body: some View {
        let count = model.count(.privacy)
        let loaded = Category.privacy.blockers.reduce(0) { $0 + (model.blockerCounts[$1] ?? 0) }
        let omitted = Category.privacy.blockers.reduce(0) { $0 + (model.omitted[$1] ?? 0) }
        Form {
            Section {
                LabeledContent("Tracker rules", value: count, format: .number)
                ProgressView(value: Double(min(count, target)), total: Double(target))
                    .accessibilityLabel("Progress to target")
                LabeledContent("Loaded in Safari", value: loaded, format: .number)
                if omitted > 0 {
                    LabeledContent("Over Safari's budget", value: omitted, format: .number)
                }
            } footer: {
                Text("Target: \(target, format: .number) or more.")
            }
            Section("By type") {
                ForEach(Category.privacy.subcategories) {
                    LabeledContent($0.name, value: model.count($0), format: .number)
                }
            }
            Section("Sources") {
                ForEach(FilterSource.catalogue.filter { $0.subcategory.blocker.category == .privacy }) {
                    SourceRow(source: $0)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Tracker Coverage")
    }
}
