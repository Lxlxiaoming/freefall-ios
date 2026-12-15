import SwiftUI

/// Draws the Freefall overlay lines (box / circle / arrow / label / card ...) that the
/// brain emits in guide mode. Coordinates are in display points.
struct InkCanvas: View {
    var scene: InkScene
    var logical: CGSize

    var body: some View {
        GeometryReader { geo in
            let lw = max(logical.width, 1)
            let lh = max(logical.height, 1)
            let s = min(geo.size.width / lw, geo.size.height / lh)
            let ox = (geo.size.width - lw * s) / 2
            let oy = (geo.size.height - lh * s) / 2
            Canvas { ctx, _ in
                ctx.translateBy(x: ox, y: oy)
                ctx.scaleBy(x: s, y: s)
                for sh in scene.shapes { draw(sh, in: &ctx) }
            }
        }
        .allowsHitTesting(false)
    }

    private func color(_ name: String?, fallback: Color = .red) -> Color {
        guard let raw = name?.lowercased(), !raw.isEmpty else { return fallback }
        if raw.hasPrefix("#"), let hex = Int(raw.dropFirst(), radix: 16) {
            let r = Double((hex >> 16) & 0xff) / 255
            let g = Double((hex >> 8) & 0xff) / 255
            let b = Double(hex & 0xff) / 255
            return Color(red: r, green: g, blue: b)
        }
        switch raw {
        case "red": return .red
        case "green": return .green
        case "blue": return .blue
        case "yellow": return .yellow
        case "orange": return .orange
        case "purple": return .purple
        case "pink": return .pink
        case "white": return .white
        case "black": return .black
        case "gray", "grey": return .gray
        case "cyan": return .cyan
        default: return fallback
        }
    }

    private func draw(_ sh: InkShape, in ctx: inout GraphicsContext) {
        let c = color(sh.color, fallback: sh.verb == "highlight" ? .yellow : .red)
        let lw = max(sh.width, 2)
        let n = sh.nums
        switch sh.verb {
        case "box", "highlight", "card", "answer":
            if n.count >= 4 {
                let rect = CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
                let path = Path(roundedRect: rect, cornerRadius: 8)
                if sh.verb == "highlight" {
                    ctx.fill(path, with: .color(c.opacity(0.28)))
                }
                ctx.stroke(path, with: .color(c), lineWidth: lw)
                if let t = sh.text, !t.isEmpty {
                    let txt = Text(t).font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                    ctx.draw(txt, at: CGPoint(x: rect.midX, y: rect.midY))
                }
            } else if let t = sh.text, !t.isEmpty {
                // card / answer without geometry: draw a banner near the middle
                let box = CGRect(x: logical.width * 0.12, y: logical.height * 0.18,
                                 width: logical.width * 0.76, height: 74)
                ctx.fill(Path(roundedRect: box, cornerRadius: 14), with: .color(Color.black.opacity(0.82)))
                ctx.stroke(Path(roundedRect: box, cornerRadius: 14), with: .color(c), lineWidth: lw)
                ctx.draw(Text(t).font(.system(size: 17, weight: .semibold)).foregroundColor(.white),
                         at: CGPoint(x: box.midX, y: box.midY))
            }
        case "circle", "ring", "spotlight":
            if n.count >= 3 {
                let r = CGRect(x: n[0] - n[2], y: n[1] - n[2], width: n[2] * 2, height: n[2] * 2)
                ctx.stroke(Path(ellipseIn: r), with: .color(c), lineWidth: lw)
            } else if n.count == 2 {
                let r = CGRect(x: n[0] - 26, y: n[1] - 26, width: 52, height: 52)
                ctx.stroke(Path(ellipseIn: r), with: .color(c), lineWidth: lw)
            }
        case "ellipse":
            if n.count >= 4 {
                let r = CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
                ctx.stroke(Path(ellipseIn: r), with: .color(c), lineWidth: lw)
            }
        case "line", "underline":
            if n.count >= 4 {
                var p = Path()
                p.move(to: CGPoint(x: n[0], y: n[1]))
                p.addLine(to: CGPoint(x: n[2], y: n[3]))
                ctx.stroke(p, with: .color(c), lineWidth: lw)
            }
        case "arrow":
            if n.count >= 4 {
                let a = CGPoint(x: n[0], y: n[1])
                let b = CGPoint(x: n[2], y: n[3])
                var p = Path()
                p.move(to: a)
                p.addLine(to: b)
                ctx.stroke(p, with: .color(c), lineWidth: lw)
                let ang = atan2(b.y - a.y, b.x - a.x)
                let head: CGFloat = 18
                var hp = Path()
                hp.move(to: b)
                hp.addLine(to: CGPoint(x: b.x - head * cos(ang - 0.45), y: b.y - head * sin(ang - 0.45)))
                hp.move(to: b)
                hp.addLine(to: CGPoint(x: b.x - head * cos(ang + 0.45), y: b.y - head * sin(ang + 0.45)))
                ctx.stroke(hp, with: .color(c), lineWidth: lw)
            }
        case "pen", "marker", "stroke", "ink":
            if n.count >= 4 {
                var p = Path()
                p.move(to: CGPoint(x: n[0], y: n[1]))
                var i = 2
                while i + 1 < n.count {
                    p.addLine(to: CGPoint(x: n[i], y: n[i + 1]))
                    i += 2
                }
                ctx.stroke(p, with: .color(c), lineWidth: sh.verb == "marker" ? lw * 3 : lw)
            }
        case "label", "text":
            if let t = sh.text, !t.isEmpty {
                let pt = n.count >= 2 ? CGPoint(x: n[0], y: n[1]) : CGPoint(x: logical.width / 2, y: 60)
                let txt = Text(t).font(.system(size: 16, weight: .bold)).foregroundColor(c)
                ctx.draw(txt, at: pt)
            }
        case "step":
            if n.count >= 3 {
                let r = CGRect(x: n[1] - 18, y: n[2] - 18, width: 36, height: 36)
                ctx.fill(Path(ellipseIn: r), with: .color(c))
                if let t = sh.text, !t.isEmpty {
                    ctx.draw(Text(t).font(.system(size: 13, weight: .bold)).foregroundColor(.white),
                             at: CGPoint(x: n[1], y: n[2] + 30))
                }
            }
        default:
            break
        }
    }
}
