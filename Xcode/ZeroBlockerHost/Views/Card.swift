import SwiftUI

extension Color {
    static let brand = Color(red: 0, green: 0.376, blue: 0.82)
}

extension View {
    func card() -> some View {
        background(.quinary, in: .rect(cornerRadius: 12))
    }
}

struct CardForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }.formStyle(.grouped)
    }
}
