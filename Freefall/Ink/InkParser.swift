import Foundation
import CoreGraphics

/// One drawing primitive parsed from a Freefall brain draw line, e.g.
///   `box 120 240 180 60 "Settings" color=red width=4 ttl=8000 @a1`
///   `arrow 400 300 520 380`
///   `circle 300 300 40`
///   `point 512 640`
/// Coordinates are in display points (top-left origin).
struct InkShape: Identifiable, Equatable {
    var id: String
    var verb: String
    var nums: [CGFloat]
    var text: String?
    var color: String?
    var width: CGFloat
    var created: Date

    var isMarker: Bool { verb == "pen" || verb == "marker" || verb == "stroke" || verb == "ink" }
}

struct InkScene: Equatable {
    var shapes: [InkShape] = []

    mutating func prune(olderThan seconds: Double, now: Date = Date()) {
        shapes.removeAll { now.timeIntervalSince($0.created) > seconds }
    }
}

enum InkParser {
    static let verbs: Set<String> = [
        "box", "circle", "ellipse", "arrow", "line", "highlight", "spotlight",
        "pen", "marker", "stroke", "ink", "label", "text", "step", "card", "answer",
        "underline", "ring"
    ]

    /// Returns true if the line looked like a draw/overlay primitive.
    @discardableResult
    static func apply(_ rawLine: String, to scene: inout InkScene) -> Bool {
        let tokens = tokenize(rawLine)
        guard let first = tokens.first else { return false }
        let verb = first.lowercased()
        if verb == "clear" {
            scene.shapes.removeAll()
            return true
        }
        if verb == "erase" {
            let target = tokens.dropFirst().first?.replacingOccurrences(of: "@", with: "")
            if let target {
                scene.shapes.removeAll { $0.id == target }
            } else {
                scene.shapes.removeAll()
            }
            return true
        }
        guard verbs.contains(verb) else { return false }

        var explicitID: String?
        var nums: [CGFloat] = []
        var words: [String] = []
        var color: String?
        var width: CGFloat = 4

        for tok in tokens.dropFirst() {
            if tok.hasPrefix("@") {
                explicitID = String(tok.dropFirst())
            } else if let eq = tok.firstIndex(of: "="), eq != tok.startIndex {
                let key = String(tok[tok.startIndex..<eq]).lowercased()
                let val = String(tok[tok.index(after: eq)...])
                switch key {
                case "color", "colour":
                    color = val
                case "width", "w":
                    if let v = Double(val) { width = CGFloat(v) }
                default:
                    break
                }
            } else if let v = Double(tok) {
                nums.append(CGFloat(v))
            } else {
                words.append(tok)
            }
        }

        let text = words.isEmpty ? nil : words.joined(separator: " ")
        scene.shapes.append(InkShape(id: explicitID ?? UUID().uuidString.lowercased(),
                                     verb: verb,
                                     nums: nums,
                                     text: text,
                                     color: color,
                                     width: width,
                                     created: Date()))
        return true
    }

    static func tokenize(_ s: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var inQuote = false
        for ch in s {
            if ch == "\"" {
                inQuote.toggle()
                continue
            }
            if ch == " " && !inQuote {
                if !cur.isEmpty {
                    out.append(cur)
                    cur = ""
                }
            } else {
                cur.append(ch)
            }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}
