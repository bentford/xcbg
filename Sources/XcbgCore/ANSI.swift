import AppKit

/// Turns text with ANSI SGR color codes (as xcb and xcbeautify write them) into an
/// attributed string. Styles carry over between calls, as they do in a terminal.
/// Other escape sequences are dropped, and carriage returns are removed.
public struct ANSIParser {
    public struct Style: Equatable {
        public var foreground: Int?   // 0–7 for the standard colors, 8–15 for bright
        public var bold = false
        public var dim = false
        public var italic = false
        public var underline = false
    }

    public private(set) var style = Style()
    public var fontSize: CGFloat

    public init(fontSize: CGFloat = 12) {
        self.fontSize = fontSize
    }

    public mutating func reset() { style = Style() }

    public mutating func attributed(_ text: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var run = ""
        var scalars = text.unicodeScalars.makeIterator()

        func flush() {
            guard !run.isEmpty else { return }
            result.append(NSAttributedString(string: run, attributes: Self.attributes(for: style, fontSize: fontSize)))
            run = ""
        }

        while let scalar = scalars.next() {
            switch scalar {
            case "\u{1B}":
                guard let next = scalars.next() else { break }
                if next == "[" {
                    var parameters = ""
                    var final: Unicode.Scalar?
                    while let c = scalars.next() {
                        if (0x40...0x7E).contains(c.value) { final = c; break }
                        parameters.unicodeScalars.append(c)
                    }
                    if final == "m" {
                        flush()
                        apply(parameters)
                    }
                } else if next == "]" {
                    // OSC: skip to BEL or ESC \
                    while let c = scalars.next(), c != "\u{07}", c != "\u{1B}" {}
                }
            case "\r":
                continue
            default:
                run.unicodeScalars.append(scalar)
            }
        }
        flush()
        return result
    }

    mutating func apply(_ parameters: String) {
        var codes = parameters.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        if codes.isEmpty { codes = [0] }
        var i = 0
        while i < codes.count {
            let code = codes[i]
            switch code {
            case 0: style = Style()
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 22: style.bold = false; style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 30...37: style.foreground = code - 30
            case 90...97: style.foreground = code - 90 + 8
            case 39: style.foreground = nil
            case 38, 48:
                // 256-color (5;n) or truecolor (2;r;g;b): not mapped, just skipped
                if i + 1 < codes.count { i += codes[i + 1] == 5 ? 2 : codes[i + 1] == 2 ? 4 : 1 }
            default: break
            }
            i += 1
        }
    }

    public static func attributes(for style: Style, fontSize: CGFloat) -> [NSAttributedString.Key: Any] {
        var font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: style.bold ? .bold : .regular)
        if style.italic {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        }
        var color = style.foreground.map(Self.color(for:)) ?? .textColor
        if style.dim {
            color = style.foreground == nil ? .secondaryLabelColor : color.withAlphaComponent(0.6)
        }
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if style.underline { attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        return attributes
    }

    /// System colors, so the log reads well in light and dark mode.
    static func color(for index: Int) -> NSColor {
        switch index % 8 {
        case 0: .secondaryLabelColor
        case 1: .systemRed
        case 2: .systemGreen
        case 3: readableYellow
        case 4: .systemBlue
        case 5: .systemPurple
        case 6: .systemTeal
        default: .textColor
        }
    }

    /// Yellow is unreadable on white, so use orange in light mode.
    static let readableYellow = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .systemYellow : .systemOrange
    }
}
