import SwiftUI

struct CustomRulesView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: CustomRule?
    @State private var draft: AdvancedDraft?
    @State private var pendingTrust: AdvancedList?

    var body: some View {
        @Bindable var model = model
        CardForm {
            Section {
                Toggle("Use Custom Rules", isOn: $model.preferences.usesCustomRules)
            }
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
            Section {
                ForEach(model.preferences.advancedLists ?? []) { list in
                    AdvancedListRow(list: list, isTrusted: trust(list)) { draft = AdvancedDraft(list: list) }
                        .contextMenu {
                            Button("Delete", role: .destructive) {
                                model.preferences.advancedLists?.removeAll { $0.id == list.id }
                            }
                        }
                }
                .onDelete { model.preferences.advancedLists?.remove(atOffsets: $0) }
                Button("Add Advanced List", systemImage: "plus") { draft = AdvancedDraft() }
            } header: {
                Text("Advanced")
            } footer: {
                Text("Paste scriptlet rules written for uBlock Origin or AdGuard. A list is off until you trust it. Advanced lists stay on this device.")
            }
        }
        .navigationTitle("Custom Rules")
        .sheet(item: $editing) { rule in
            NavigationStack { RuleEditor(rule: rule) }
        }
        .sheet(item: $draft) { draft in
            NavigationStack { AdvancedListEditor(draft: draft) }
        }
        .alert("Trust This List?", isPresented: isAskingForTrust, presenting: pendingTrust) { list in
            Button("Trust This List") {
                guard let index = model.preferences.advancedLists?.firstIndex(of: list) else { return }
                model.preferences.advancedLists?[index].trust()
            }
            Button("Cancel", role: .cancel) {}
        } message: { list in
            Text("Scripts in \u{201C}\(list.name)\u{201D} can read and change pages on \(list.runsOnEverySite ? "every site you visit" : "the sites it names"). Only trust a list if you know where it came from.")
        }
    }

    private var isAskingForTrust: Binding<Bool> {
        Binding { pendingTrust != nil } set: { if !$0 { pendingTrust = nil } }
    }

    private func trust(_ list: AdvancedList) -> Binding<Bool> {
        Binding {
            list.isTrusted
        } set: { isTrusted in
            if isTrusted {
                pendingTrust = list
            } else if let index = model.preferences.advancedLists?.firstIndex(where: { $0.id == list.id }) {
                model.preferences.advancedLists?[index].distrust()
            }
        }
    }
}

private struct AdvancedDraft: Identifiable {
    var id = UUID()
    var name = ""
    var text = ""

    init() {}

    init(list: AdvancedList) {
        id = list.id
        name = list.name
        text = list.text
    }
}

private struct AdvancedListRow: View {
    let list: AdvancedList
    @Binding var isTrusted: Bool
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading) {
            Button(action: edit) {
                VStack(alignment: .leading) {
                    Text(list.name)
                    Text("Rules understood: \(list.understood). Skipped: \(list.skipped).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edits this list")
            Toggle("Trust This List", isOn: $isTrusted)
                .accessibilityLabel("Trust \(list.name)")
        }
    }
}

private struct AdvancedListEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var draft: AdvancedDraft
    @State private var problem: String?

    var body: some View {
        CardForm {
            Section {
                TextField("Name", text: $draft.name, prompt: Text("My list"))
            }
            Section {
                TextEditor(text: $draft.text)
                    .font(.body.monospaced())
                    .frame(minHeight: 200)
                    .plainTextInput()
                    .accessibilityLabel("Rules")
            } header: {
                Text("Rules")
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("One rule per line, such as example.com##+js(set-constant, ads, false). Changing the rules turns trust off.")
                }
            }
        }
        .navigationTitle("Advanced List")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save)
                    .disabled(name.isEmpty || draft.text.isEmpty)
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }

    private var name: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        var lists = model.preferences.advancedLists ?? []
        do {
            if let index = lists.firstIndex(where: { $0.id == draft.id }) {
                lists[index].name = name
                try lists[index].replaceText(with: draft.text)
            } else {
                lists.append(try AdvancedList(id: draft.id, name: name, text: draft.text))
            }
        } catch AdvancedList.Problem.tooLong {
            problem = "This list is too long. Shorten it and try again."
            return
        } catch {
            problem = "ZeroBlocker found no scriptlet rules it can run in this text."
            return
        }
        model.preferences.advancedLists = lists
        dismiss()
    }
}

private struct RuleEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var rule: CustomRule
    @State private var problem: String?

    var body: some View {
        CardForm {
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
        CardForm {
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
        .navigationTitle("Whitelist")
    }

    private var savedDomains: [String] {
        let typed = Domain.normalized(entry)
        return Set(model.preferences.whitelist + (model.preferences.adsAllowed ?? [])).sorted().filter { $0 != typed }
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
            if model.preferences.allowsAds(on: domain) {
                Toggle("Still block trackers here", isOn: keepsTrackers)
            }
        }
    }

    private var keepsTrackers: Binding<Bool> {
        Binding {
            !model.preferences.isWhitelisted(domain)
        } set: {
            model.setWhitelisted(true, host: domain, keepsTrackers: $0)
        }
    }

    private var answer: Binding<Bool> {
        Binding {
            !model.preferences.allowsAds(on: domain)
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
