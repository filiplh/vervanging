import SwiftUI

/// A numbered jersey (#304, the owner's approved proposal): the player's number on a sleeveless shirt, drawn in the
/// colour around it. On a roster row it is ink on the page; in the form's preview LED amber on the board. The outline is
/// the proposal's own drawing, on a 52-unit grid; the number is in Compressed Black, like every number of the look.
struct JerseyMark: View {
    let number: String
    let size: CGFloat

    var body: some View {
        ZStack {
            JerseyOutline().stroke(style: StrokeStyle(lineWidth: size * 1.75 / 52, lineJoin: .round))
            JerseyTrim().stroke(lineWidth: size * 1.1 / 52).opacity(0.65)
            Text(verbatim: number)
                .font(.system(size: size * 0.46, weight: .black).width(.compressed).monospacedDigit())
                .lineLimit(1)
                .fixedSize()
                .offset(y: size * 0.045)
        }
        .frame(width: size, height: size)
    }
}

/// The shirt's outline on a 52-unit square.
private struct JerseyOutline: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 17, y: 2))
        path.addLine(to: CGPoint(x: 9.5, y: 4.5))
        path.addQuadCurve(to: CGPoint(x: 3.5, y: 20), control: CGPoint(x: 10.5, y: 16.5))
        path.addLine(to: CGPoint(x: 5.5, y: 49))
        path.addQuadCurve(to: CGPoint(x: 46.5, y: 49), control: CGPoint(x: 26, y: 52))
        path.addLine(to: CGPoint(x: 48.5, y: 20))
        path.addQuadCurve(to: CGPoint(x: 42.5, y: 4.5), control: CGPoint(x: 41.5, y: 16.5))
        path.addLine(to: CGPoint(x: 35, y: 2))
        path.addQuadCurve(to: CGPoint(x: 17, y: 2), control: CGPoint(x: 26, y: 15))
        path.closeSubpath()
        return path.applying(CGAffineTransform(scaleX: rect.width / 52, y: rect.height / 52))
    }
}

/// The lines inside it: the armholes, the hem and the neck.
private struct JerseyTrim: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 13, y: 4))
        path.addQuadCurve(to: CGPoint(x: 4, y: 23), control: CGPoint(x: 13.5, y: 17))
        path.move(to: CGPoint(x: 39, y: 4))
        path.addQuadCurve(to: CGPoint(x: 48, y: 23), control: CGPoint(x: 38.5, y: 17))
        path.move(to: CGPoint(x: 6, y: 45.4))
        path.addQuadCurve(to: CGPoint(x: 46, y: 45.4), control: CGPoint(x: 26, y: 48))
        path.move(to: CGPoint(x: 14.4, y: 3))
        path.addQuadCurve(to: CGPoint(x: 37.6, y: 3), control: CGPoint(x: 26, y: 20))
        return path.applying(CGAffineTransform(scaleX: rect.width / 52, y: rect.height / 52))
    }
}
