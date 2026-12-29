import SwiftUI

struct CategoryView: View {
    @Environment(AppModel.self) private var model
    @State private var result: String?
    @State private var isVerifying = false
    let category: Category

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Toggle(category.toggleTitle, isOn: $model.preferences.categories.contains(category))
            } footer: {
                Text(model.hasCounts ? "\(model.count(category)) rules" : "Loading rules")
            }
            if category.subcategories.count > 1 {
                Section("Subcategories") {
                    ForEach(category.subcategories) { subcategory in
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
                .disabled(isVerifying)
            } footer: {
                if let result { Text(result) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(category.name)
        .onChange(of: model.preferences) { result = nil }
    }

    private func detail(for subcategory: Subcategory) -> String {
        guard model.preferences.subcategories.contains(subcategory) else { return "Off" }
        guard model.hasCounts else { return "Loading rules" }
        let count = model.count(subcategory)
        return count == 0 ? "No rules yet" : "\(count.formatted()) rules"
    }

    private func verify() async {
        isVerifying = true
        defer { isVerifying = false }
        do {
            let files = try await model.files(for: model.preferences).files
            for blocker in category.blockers {
                guard let data = files[blocker] else { continue }
                try await RuleVerifier.verify(data)
            }
            result = "Safari's rule compiler accepts these filters."
        } catch {
            result = "These filters have a problem. \(error.localizedDescription)"
        }
    }
}
