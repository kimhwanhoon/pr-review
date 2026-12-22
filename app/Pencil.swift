import SwiftUI

// The look: an editor's blue pencil. Everything the app marks, it marks by hand.

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { look in
            let hex = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
    static let pencil = Color(light: 0x2B59C3, dark: 0x86A8FF)
    static let important = Color(light: 0xC2331F, dark: 0xFF8370)
    static let existing = Color(light: 0x8A5A00, dark: 0xE5B454)
    static let settled = Color(light: 0x23744A, dark: 0x6CCB95)
    static let codePaper = Color(light: 0xF4F6FA, dark: 0x17191E)
}

/// A line drawn by hand: it wavers, and never the same way for two seeds.
struct Stroke: Shape {
    var seed = 0
    func path(in rect: CGRect) -> Path {
        let s = Double(abs(seed) % 97)
        return Path { p in
            for x in stride(from: 0, through: rect.width, by: 3) {
                let y = rect.midY + sin(x / 23 + s) * 0.9 + sin(x / 7.3 + s * 2) * 0.35 + (x / max(rect.width, 1) - 0.5) * -1.6
                let point = CGPoint(x: rect.minX + x, y: y)
                x == 0 ? p.move(to: point) : p.addLine(to: point)
            }
        }
    }
}

/// Draws itself once when it appears.
struct Underline: View {
    let color: Color, seed: Int
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Stroke(seed: seed)
            .trim(from: 0, to: drawn || still ? 1 : 0)
            .stroke(color.opacity(0.9), style: .init(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            .frame(height: 5)
            .onAppear { withAnimation(.easeOut(duration: 0.45).delay(0.15)) { drawn = true } }
            .accessibilityHidden(true)
    }
}

/// Counts the way people do on paper: four strokes, then one across.
struct Tally: View {
    let count: Int
    private let shown = 25

    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<(min(count, shown) + 4) / 5, id: \.self) { group in
                let marks = min(min(count, shown) - group * 5, 5)
                Path { p in
                    for i in 0..<min(marks, 4) {
                        let x = Double(i) * 4 + 1.5, lean = sin(Double(group * 5 + i) * 2.4)
                        p.move(to: CGPoint(x: x + lean * 0.7, y: 1.5 + lean * 0.6))
                        p.addLine(to: CGPoint(x: x - lean * 0.6, y: 12.5 - lean * 0.5))
                    }
                    if marks == 5 {
                        p.move(to: CGPoint(x: -1, y: 10.5))
                        p.addLine(to: CGPoint(x: 16, y: 3.5))
                    }
                }
                .stroke(Color.pencil, style: .init(lineWidth: 1.7, lineCap: .round))
                .frame(width: 15, height: 14)
            }
            if count > shown { Text("+\(count - shown)").font(.caption).foregroundStyle(Color.pencil) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count)번 살펴봄")
    }
}

/// The lines around a finding, with the line itself underlined.
struct Excerpt: View {
    let code: [String], first: Int, marked: Int, color: Color

    var body: some View {
        let indent = code.filter { !$0.allSatisfy(\.isWhitespace) }.map { $0.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 3) {
                ForEach(Array(code.enumerated()), id: \.offset) { i, line in
                    GridRow {
                        Text(String(first + i)).foregroundStyle(first + i == marked ? AnyShapeStyle(color) : AnyShapeStyle(.tertiary)).gridColumnAlignment(.trailing)
                        let text = String(line.dropFirst(indent)).replacingOccurrences(of: "\t", with: "    ")
                        let blank = text.prefix { $0 == " " }
                        HStack(spacing: 0) {
                            Text(blank)
                            Text(highlight(String(text.dropFirst(blank.count))))
                                .padding(.bottom, first + i == marked ? 4 : 0)
                                .overlay(alignment: .bottom) { if first + i == marked { Underline(color: color, seed: marked) } }
                        }
                        .fixedSize()
                    }
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .textSelection(.enabled)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
        .scrollIndicators(.never)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.codePaper, in: .rect(cornerRadius: 6))
    }
}

private let syntax: [(NSRegularExpression, Color)] = [
    (#"\b(as|async|await|break|case|catch|class|const|continue|def|default|del|elif|else|enum|except|export|extends|False|false|finally|fn|for|from|func|function|if|impl|import|in|interface|is|lambda|let|match|new|None|not|null|or|and|pass|pub|raise|return|self|static|struct|switch|this|throw|True|true|try|type|undefined|use|var|void|while|with|yield)\b"#, Color(light: 0x7A3E9D, dark: 0xC99BE8)),
    (#"\b\d[\d_.]*\b"#, Color(light: 0x8A5A00, dark: 0xE5B454)),
    (#""(\\.|[^"\\])*"|'(\\.|[^'\\])*'|`(\\.|[^`\\])*`"#, Color(light: 0x23744A, dark: 0x8FCFA8)),
    (#"(?<!:)//.*$|^\s*#.*$|(?<=\s)# .*$|/\*.*?\*/|^\s*\*.*$"#, .secondary),
].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

/// shortcut: colours one line at a time, so a string or comment that spans lines is not recognised
func highlight(_ line: String) -> AttributedString {
    var text = AttributedString(line)
    for (pattern, color) in syntax {
        for match in pattern.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
            if let r = Range(match.range, in: line), let range = Range(r, in: text) { text[range].foregroundColor = color }
        }
    }
    return text
}

func markdown(_ text: String) -> AttributedString {
    (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
}

/// The first sentence, and the rest. A full stop inside `code` or after "e.g." does not end a sentence.
func headline(_ text: String) -> (String, String) {
    var inCode = false
    for i in text.indices {
        if text[i] == "`" { inCode.toggle() }
        let after = text.index(after: i)
        let short = ["e.g", "i.e", "vs", "cf"].contains { text[..<i].hasSuffix($0) }
        if !inCode, text[i] == "\n" || (text[i] == "." && !short && after < text.endIndex && text[after] == " ") {
            return (text[..<i].trimmingCharacters(in: .whitespaces), text[after...].trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
    return (text.hasSuffix(".") ? String(text.dropLast()) : text, "")
}
