import SwiftUI

struct LogoMark: Shape {
    var hasSlash = true

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 12, y: 2.6))
        path.addCurve(to: CGPoint(x: 19.8, y: 9.5), control1: CGPoint(x: 17.3, y: 2.6), control2: CGPoint(x: 19.8, y: 5))
        path.addCurve(to: CGPoint(x: 12, y: 21.5), control1: CGPoint(x: 19.8, y: 15.2), control2: CGPoint(x: 17, y: 18.9))
        path.addCurve(to: CGPoint(x: 4.2, y: 9.5), control1: CGPoint(x: 7, y: 18.9), control2: CGPoint(x: 4.2, y: 15.2))
        path.addCurve(to: CGPoint(x: 12, y: 2.6), control1: CGPoint(x: 4.2, y: 5), control2: CGPoint(x: 6.7, y: 2.6))
        path.closeSubpath()
        if hasSlash {
            path.move(to: CGPoint(x: 9.3, y: 13.5))
            path.addLine(to: CGPoint(x: 14.7, y: 8.1))
        }
        let scale = min(rect.width, rect.height) / 24
        return path.applying(
            CGAffineTransform(translationX: rect.midX, y: rect.midY)
                .scaledBy(x: scale, y: scale)
                .translatedBy(x: -12, y: -12)
        )
    }

    static func style(for size: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: size * 2.3 / 24, lineCap: .round, lineJoin: .round)
    }
}

struct Logo: View {
    let size: CGFloat
    var isOn = true

    var body: some View {
        LogoMark(hasSlash: isOn)
            .stroke(.white, style: LogoMark.style(for: size * 0.645))
            .frame(width: size * 0.645, height: size * 0.645)
            .frame(width: size, height: size)
            .background(isOn ? Color.brand : .gray, in: .rect(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}

#if os(macOS)
extension NSImage {
    static func menuBarLogo(isOn: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let style = LogoMark.style(for: 18)
            context.setLineWidth(style.lineWidth)
            context.setLineCap(style.lineCap)
            context.setLineJoin(style.lineJoin)
            context.addPath(LogoMark(hasSlash: isOn).path(in: rect).cgPath)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }
}
#endif
