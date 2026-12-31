import MnesaCore
import SwiftUI

/// The approved line icons, as the exact path data from assets/icons.
enum Glyph: String {
    case water, move, eye, bell, book, heart, clock, infinity, sliders, sort, trash, silent

    init(_ icon: ReminderIcon) { self = Glyph(rawValue: icon.rawValue)! }

    var data: String {
        switch self {
        case .water: "M12 3C10 7 5 11 5 15a7 7 0 0 0 14 0c0-4-5-8-7-12Z M8.5 15a3.5 3.5 0 0 0 3.5 3.5"
        case .move: "M12 3a2 2 0 1 0 .01 0 M3 8l9 3 9-3 M12 11v4 M7 21l5-6 5 6"
        case .eye: "M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12Z M15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0"
        case .bell: "M18 9a6 6 0 0 0-12 0c0 6-3 6-3 8h18c0-2-3-2-3-8 M10 20q2 3 4 0"
        case .book: "M12 6Q7 3 2 5v14q5-2 10 1 5-3 10-1V5q-5-2-10 1v14"
        case .heart: "M12 21 3.5 12.5a5.6 5.6 0 0 1 8.5-7.2 5.6 5.6 0 0 1 8.5 7.2Z"
        case .clock: "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0 M12 7v5l3 2"
        case .infinity: "M12 12C8 5 2 6 2 12s6 7 10 0 10-6 10 0-6 7-10 0Z"
        case .sliders: "M4 6h7m5 0h4M4 12h2m5 0h9M4 18h9m5 0h2 M16 6a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0 M11 12a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0 M18 18a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0"
        case .sort: "M7 4v16m-4-4 4 4 4-4M17 20V4m-4 4 4-4 4 4"
        case .trash: "M3 6h18M6 6l1 15h10l1-15M9 6V3h6v3M10 10v7m4-7v7"
        case .silent: "M18 9a6 6 0 0 0-9-5 M6 7c0 7-3 8-3 10h14 M10 20q2 3 4 0 M3 3l18 18"
        }
    }
}

struct Icon: View {
    var glyph: Glyph
    var size: CGFloat

    init(_ glyph: Glyph, _ size: CGFloat) {
        self.glyph = glyph
        self.size = size
    }

    var body: some View {
        SVGShape(data: glyph.data, viewBox: 24)
            .stroke(style: StrokeStyle(lineWidth: 1.65 * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct Mark: View {
    var body: some View {
        ZStack {
            SVGShape(data: "M3 23V12a6.5 6.5 0 0 1 13 0v9a6.5 6.5 0 0 0 13 0v-9a6.5 6.5 0 0 0-13 0v9a6.5 6.5 0 0 1-13 0", viewBox: 32)
                .stroke(style: StrokeStyle(lineWidth: 2.7 * 30 / 32, lineCap: .round))
            SVGShape(data: "M24.8 14a2.3 2.3 0 1 1-4.6 0 2.3 2.3 0 1 1 4.6 0Z", viewBox: 32).fill()
        }
        .foregroundStyle(Color.mint)
        .frame(width: 30, height: 30)
        .accessibilityHidden(true)
    }
}

/// assets/waves.svg: 27 lines that step evenly, stretched to the whole card.
struct Waves: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 350, y: size.height / 190)
            for i in 0..<27 {
                let n = CGFloat(i)
                var path = Path()
                path.move(to: CGPoint(x: 107 + 5 * n, y: 210))
                path.addCurve(to: CGPoint(x: 390, y: 22 + 5 * n),
                              control1: CGPoint(x: 270 + 5 * n, y: 130), control2: CGPoint(x: 155 + 6 * n, y: -15 + 4 * n))
                context.stroke(path, with: .color(Color(0xA6E6CE, light: 0x2C8A69).opacity(0.1 + 0.006 * n)), lineWidth: 0.8)
            }
        }
        .accessibilityHidden(true)
    }
}

struct SVGShape: Shape {
    var data: String
    var viewBox: CGFloat

    func path(in rect: CGRect) -> Path {
        SVGPath.path(data).applying(CGAffineTransform(scaleX: rect.width / viewBox, y: rect.height / viewBox)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

/// Reads SVG path data: M, L, H, V, C, S, Q, A and Z in both cases.
enum SVGPath {
    private static let cache = NSCache<NSString, CGPath>()

    static func path(_ data: String) -> Path {
        if let path = cache.object(forKey: data as NSString) { return Path(path) }
        let path = parse(data)
        cache.setObject(path.cgPath, forKey: data as NSString)
        return path
    }

    static func parse(_ data: String) -> Path {
        var path = Path(), scanner = Tokens(data), point = CGPoint.zero, start = CGPoint.zero, command: Character = "M"
        var lastControl: CGPoint? // The second control point of a cubic curve, which S mirrors.
        while let next = scanner.command(after: command) {
            command = next
            let relative = command.isLowercase, origin = relative ? point : .zero
            func pair() -> CGPoint { CGPoint(x: origin.x + scanner.number(), y: origin.y + scanner.number()) }
            let mirrored = lastControl.map { CGPoint(x: 2 * point.x - $0.x, y: 2 * point.y - $0.y) } ?? point
            lastControl = nil
            switch command.lowercased() {
            case "m":
                point = pair(); start = point; path.move(to: point)
                command = relative ? "l" : "L" // Further pairs are lines.
            case "l": point = pair(); path.addLine(to: point)
            case "h": point.x = origin.x + scanner.number(); path.addLine(to: point)
            case "v": point.y = origin.y + scanner.number(); path.addLine(to: point)
            case "c":
                let a = pair(), b = pair()
                point = pair(); path.addCurve(to: point, control1: a, control2: b)
                lastControl = b
            case "s":
                let b = pair()
                point = pair(); path.addCurve(to: point, control1: mirrored, control2: b)
                lastControl = b
            case "q":
                let a = pair()
                point = pair(); path.addQuadCurve(to: point, control: a)
            case "a":
                let radius = scanner.number()
                _ = scanner.number(); _ = scanner.number() // Every arc here is circular, so rotation has no effect.
                let large = scanner.flag(), sweep = scanner.flag(), end = pair()
                addArc(&path, from: point, to: end, radius: radius, large: large, sweep: sweep)
                point = end
            case "z": path.closeSubpath(); point = start
            default: preconditionFailure("Unsupported path command \(command)")
            }
        }
        return path
    }

    private static func addArc(_ path: inout Path, from: CGPoint, to: CGPoint, radius: CGFloat, large: Bool, sweep: Bool) {
        let dx = to.x - from.x, dy = to.y - from.y, distance = hypot(dx, dy)
        guard distance > 0 else { return }
        let r = max(radius, distance / 2), height = sqrt(max(0, r * r - distance * distance / 4))
        let side: CGFloat = large == sweep ? -1 : 1
        let center = CGPoint(x: (from.x + to.x) / 2 - side * height * dy / distance, y: (from.y + to.y) / 2 + side * height * dx / distance)
        path.addArc(center: center, radius: r, startAngle: .radians(atan2(from.y - center.y, from.x - center.x)),
                    endAngle: .radians(atan2(to.y - center.y, to.x - center.x)), clockwise: !sweep)
    }

    private struct Tokens {
        private let characters: [Character]
        private var index = 0
        init(_ text: String) { characters = Array(text) }

        private mutating func skip() {
            while index < characters.count, characters[index] == " " || characters[index] == "," { index += 1 }
        }
        /// The next letter, or the previous command again when numbers follow.
        mutating func command(after previous: Character) -> Character? {
            skip()
            guard index < characters.count else { return nil }
            guard characters[index].isLetter else { return previous }
            defer { index += 1 }
            return characters[index]
        }
        mutating func flag() -> Bool {
            skip()
            defer { index += 1 }
            return characters[index] == "1"
        }
        mutating func number() -> CGFloat {
            skip()
            let start = index
            var hasPoint = false
            while index < characters.count {
                let c = characters[index]
                if c == "." { if hasPoint { break }; hasPoint = true }
                else if c == "-" { if index > start { break } }
                else if !c.isNumber { break }
                index += 1
            }
            return CGFloat(Double(String(characters[start..<index])) ?? 0)
        }
    }
}
