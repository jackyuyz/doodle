import PencilKit
import SwiftUI

extension Tool {
    var isBrush: Bool { self == .pen || self == .highlighter }
    var widths: [CGFloat] { self == .highlighter ? [10, 18, 28, 40] : [1.5, 3, 6, 10] }
    var colors: [(name: String, rgb: Int)] {
        self == .highlighter
            ? [("Yellow", 0xFFDA14), ("Green", 0x54E986), ("Sky", 0x42CAFF), ("Pink", 0xFF75BC), ("Orange", 0xFF933B)]
            : [("Black", 0x000000), ("Blue", 0x2457DC), ("Red", 0xD22D42), ("Teal", 0x097861), ("Purple", 0x833DD2)]
    }
}

struct BrushStyle: Codable, Equatable {
    var rgb: Int
    var width: CGFloat

    var color: Color {
        Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
              blue: Double(rgb & 255) / 255)
    }

    mutating func setColor(_ color: Color) {
        let value = color.resolve(in: EnvironmentValues())
        func byte(_ value: Float) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        rgb = byte(value.red) << 16 | byte(value.green) << 8 | byte(value.blue)
    }

    func inkingTool(for tool: Tool) -> PKInkingTool {
        let type: PKInkingTool.InkType = tool == .highlighter ? .marker : .pen
        let range = type.validWidthRange
        // Keep printed characters legible even for dark custom swatches.
        let ink = UIColor(color).withAlphaComponent(type == .marker ? 0.55 : 1)
        return PKInkingTool(type, color: ink, width: min(range.upperBound, max(range.lowerBound, width)))
    }
}

/// Only the completed PencilKit strokes travel with the note.
@MainActor @Observable
final class BrushPreferences {
    private var styles: [Tool: BrushStyle] = [:]
    private let defaults: UserDefaults

    init() {
        #if DEBUG
        if let test = ProcessInfo.processInfo.environment["DOODLE_TEST_PAGE"] {
            defaults = UserDefaults(suiteName: "doodle.test.\(test)") ?? .standard
        } else { defaults = .standard }
        #else
        defaults = .standard
        #endif
        for tool in [Tool.pen, .highlighter] {
            if let data = defaults.data(forKey: key(tool)),
               let style = try? JSONDecoder().decode(BrushStyle.self, from: data),
               (0...0xFFFFFF).contains(style.rgb), tool.widths.contains(style.width) {
                styles[tool] = style
            } else {
                styles[tool] = BrushStyle(rgb: tool.colors[0].rgb, width: tool.widths[1])
            }
        }
    }

    private func key(_ tool: Tool) -> String { "brush.v1." + tool.icon }

    subscript(tool: Tool) -> BrushStyle? {
        get { styles[tool] }
        set {
            guard tool.isBrush, let newValue, newValue != styles[tool] else { return }
            styles[tool] = newValue
            defaults.set(try? JSONEncoder().encode(newValue), forKey: key(tool))
        }
    }
}

struct InkToolbar: View {
    let editor: Editor
    let accent: Color
    @State private var showingStyle = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Tool.allCases.filter { $0 != .pdf || editor.background != nil }, id: \.self) { tool in
                let active = editor.tool == tool
                Button {
                    if active && tool.isBrush { showingStyle = true; return }
                    editor.selected.removeAll()
                    editor.tool = active && (tool == .pdf || tool == .text) ? .pen : tool
                } label: {
                    Image(systemName: tool.icon)
                        .font(.system(size: 19, weight: .medium))
                        .frame(width: 44, height: 40)
                        .background(active ? accent : .clear, in: Capsule())
                        .foregroundStyle(active ? .white : .primary)
                        .frame(height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(tool.rawValue).accessibilityIdentifier(tool.icon)
                .accessibilityAddTraits(active ? .isSelected : [])
                .help(tool.rawValue)
            }
            if let style = editor.brushes[editor.tool] {
                let tool = editor.tool
                Button { showingStyle = true } label: {
                    HStack(spacing: 5) {
                        Circle().fill(style.color).frame(width: 21, height: 21)
                            .overlay(Circle().stroke(.black.opacity(0.14)))
                        Image(systemName: "chevron.down").font(.caption2.bold())
                    }.frame(width: 54, height: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("brushStyle")
                .accessibilityLabel("\(tool.rawValue) color and width")
                .accessibilityValue("\(tool.colors.first { $0.rgb == style.rgb }?.name ?? "Custom"), \(style.width.formatted()) pt")
                .popover(isPresented: $showingStyle) {
                    BrushPanel(tool: tool, style: Binding(
                        get: { editor.brushes[tool] ?? style },
                        set: { editor.brushes[tool] = $0 }
                    ), accent: accent)
                    .presentationCompactAdaptation(.popover)
                }
            }
        }
    }
}

private struct BrushPanel: View {
    let tool: Tool
    @Binding var style: BrushStyle
    let accent: Color
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(tool.rawValue).font(.headline)
                Spacer()
                Button("Done") { dismiss() }.foregroundStyle(accent).accessibilityIdentifier("brushDone")
            }
            HStack(spacing: 6) {
                ForEach(tool.colors, id: \.rgb) { swatch in
                    let selected = style.rgb == swatch.rgb
                    Button { style.rgb = swatch.rgb } label: {
                        Circle().fill(BrushStyle(rgb: swatch.rgb, width: style.width).color)
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(.black.opacity(0.1)))
                            .padding(4).overlay(Circle().stroke(selected ? accent : .clear, lineWidth: 2))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(swatch.name).accessibilityIdentifier("ink" + swatch.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                ColorPicker("Custom color", selection: Binding(get: { style.color }, set: { style.setColor($0) }),
                            supportsOpacity: false)
                    .labelsHidden().frame(width: 44, height: 44).accessibilityIdentifier("customInk")
            }
            Divider()
            HStack(spacing: 6) {
                ForEach(tool.widths, id: \.self) { width in
                    let selected = width == style.width
                    Button { style.width = width } label: {
                        Capsule().fill(style.color)
                            .frame(width: 40, height: tool == .highlighter ? width / 2 : width)
                            .overlay(Capsule().stroke(.black.opacity(0.12)))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(selected ? accent.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? accent : .clear, lineWidth: 1.5))
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("\(width.formatted()) points")
                    .accessibilityIdentifier("width-\(width)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .buttonStyle(.plain).tint(accent).frame(width: 294).padding(20)
    }
}
