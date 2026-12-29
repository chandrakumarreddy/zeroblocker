import SwiftUI

extension Color {
    static let page = Color(red: 0.035, green: 0.043, blue: 0.09)
    static let card = Color(red: 0.086, green: 0.098, blue: 0.145)
    static let cardBorder = Color.white.opacity(0.12)
}

extension View {
    func pageBackground() -> some View {
        #if os(visionOS)
        self
        #else
        background(Color.page.ignoresSafeArea())
        #endif
    }

    func card(isSelected: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        #if os(visionOS)
        let fill = AnyShapeStyle(.thinMaterial)
        #else
        let fill = AnyShapeStyle(Color.card)
        #endif
        return background(fill, in: shape)
            .overlay {
                shape.strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.cardBorder))
            }
    }
}

struct CardForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(visionOS)
        Form { content }.formStyle(.grouped)
        #else
        Form {
            Group { content }.listRowBackground(Color.card)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .pageBackground()
        #endif
    }
}
