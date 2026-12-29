import SwiftUI

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var page = 0
    let finish: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            ScrollView {
                VStack(spacing: 24) {
                    switch page {
                    case 0: welcome
                    case 1: howItWorks
                    default: activate
                    }
                }
                .frame(maxWidth: 440)
                .padding()
            }
            .defaultScrollAnchor(.center)
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(index == page ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary))
                        .frame(width: 8, height: 8)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(page + 1) of 3")
            Button {
                if page < 2 { page += 1 } else { finish() }
            } label: {
                Text(page < 2 ? "Continue" : "Done").frame(maxWidth: 320)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(.vertical, 32)
        .padding(.horizontal)
    }

    @ViewBuilder private var welcome: some View {
        Image(systemName: "shield.lefthalf.filled")
            .font(.system(size: 96))
            .foregroundStyle(.tint)
            .accessibilityHidden(true)
        Text("ZeroBlocker").font(.largeTitle.bold())
        Text("Block ads, trackers, and annoyances in Safari.")
            .font(.title3)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private var howItWorks: some View {
        Text("How it works").font(.title.bold())
        card("Content Blocker", "shield", "Safari blocks ads and trackers before they load.")
        card("Scripts", "curlybraces", "Handles ads that rules alone can't block.")
        #if os(iOS)
        if InAppFilterController.shared.isIncluded {
            card("In-App Tracking", "app.badge", "Blocks trackers inside other apps. You turn it on separately.")
        }
        #endif
    }

    @ViewBuilder private var activate: some View {
        Text("Activate in Safari").font(.title.bold())
        Text("Turn on every ZeroBlocker extension in \(SafariSettings.path).")
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
        OpenSafariSettingsButton()
    }

    private func card(_ title: String, _ symbol: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(width: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .background(.quinary, in: .rect(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

struct OpenSafariSettingsButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button("Open Safari Settings") {
            Task {
                do {
                    try await SafariSettings.open()
                } catch {
                    model.message = "Safari settings could not be opened. Go to \(SafariSettings.path)."
                }
            }
        }
    }
}
