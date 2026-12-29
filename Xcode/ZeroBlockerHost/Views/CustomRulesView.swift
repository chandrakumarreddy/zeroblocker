import SwiftUI

struct CustomRulesView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: CustomRule?

    var body: some View {
        @Bindable var model = model
        Form {
            Section("Custom") {
                ForEach(model.preferences.customRules) { rule in
                    Button(rule.summary) { editing = rule }
                        .foregroundStyle(.primary)
                        .contextMenu {
                            Button("Delete", role: .destructive) {
                                model.preferences.customRules.removeAll { $0.id == rule.id }
                            }
                        }
                }
                .onDelete { model.preferences.customRules.remove(atOffsets: $0) }
                Button("Add Rule", systemImage: "plus") { editing = CustomRule() }
            }
            Section {
                NavigationLink("Whitelist") { WhitelistView() }
            } footer: {
                Text("Custom rules run in the Ads extension, even when the Ads category is off.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Custom Rules")
        .sheet(item: $editing) { rule in
            NavigationStack { RuleEditor(rule: rule) }
        }
    }
}

private struct RuleEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var rule: CustomRule
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Picker("Action", selection: $rule.kind) {
                    ForEach(CustomRule.Kind.allCases) { Text($0.name).tag($0) }
                }
                TextField(fieldTitle, text: $rule.value, prompt: Text(prompt))
                    .plainTextInput()
                if rule.kind == .blockURL {
                    TextField("URL parameter", text: $rule.parameter, prompt: Text("Optional, such as utm_source"))
                        .plainTextInput()
                }
            } footer: {
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            if rule.kind == .blockURL {
                Section {
                    ForEach(ResourceType.allCases) { type in
                        Toggle(type.name, isOn: $rule.resourceTypes.contains(type))
                    }
                } header: {
                    Text("Resource types")
                } footer: {
                    Text("Leave all off to match everything.")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Rule")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { Task { await save() } }
                    .disabled(rule.value.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }

    private var fieldTitle: String {
        switch rule.kind {
        case .blockURL: "URL pattern"
        case .hideElement: "CSS selector"
        case .blockCookies: "Domain"
        }
    }

    private var prompt: String {
        switch rule.kind {
        case .blockURL: "example\\.com/ads"
        case .hideElement: ".newsletter-popup"
        case .blockCookies: "example.com"
        }
    }

    private func save() async {
        var saved = rule
        saved.value = rule.value.trimmingCharacters(in: .whitespaces)
        saved.parameter = rule.parameter.trimmingCharacters(in: .whitespaces)
        if saved.kind == .blockCookies {
            guard let domain = Domain.normalized(saved.value) else {
                problem = "Enter a domain such as example.com."
                return
            }
            saved.value = domain
        }
        do {
            try await RuleVerifier.verify([RuleBuilder.rule(for: saved)])
        } catch {
            problem = "Safari can't use this rule. Check the pattern and try again."
            return
        }
        if let index = model.preferences.customRules.firstIndex(where: { $0.id == saved.id }) {
            model.preferences.customRules[index] = saved
        } else {
            model.preferences.customRules.append(saved)
        }
        dismiss()
    }
}

struct WhitelistView: View {
    @Environment(AppModel.self) private var model
    @State private var entry = ""

    var body: some View {
        Form {
            Section {
                TextField("Website", text: $entry, prompt: Text("example.com"))
                    .plainTextInput()
                if let domain = Domain.normalized(entry) {
                    BlockQuestion(domain: domain) { entry = "" }
                }
            } footer: {
                Text("Enter a website to choose. No turns ZeroBlocker off there and on its subdomains.")
            }
            Section {
                ForEach(savedDomains, id: \.self) { BlockQuestion(domain: $0) }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Whitelist")
    }

    private var savedDomains: [String] {
        let typed = Domain.normalized(entry)
        return model.preferences.whitelist.filter { $0 != typed }
    }
}

private struct BlockQuestion: View {
    @Environment(AppModel.self) private var model
    let domain: String
    var onAnswer: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading) {
            Text("Block ads on \(domain)?")
                .accessibilityHidden(true)
            Picker("Block ads on \(domain)?", selection: answer) {
                Text("Yes").tag(true)
                Text("No").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private var answer: Binding<Bool> {
        Binding {
            !model.preferences.isWhitelisted(domain)
        } set: {
            model.setWhitelisted(!$0, host: domain)
            onAnswer()
        }
    }
}

private extension View {
    func plainTextInput() -> some View {
        #if os(macOS)
        autocorrectionDisabled()
        #else
        autocorrectionDisabled().textInputAutocapitalization(.never)
        #endif
    }
}
