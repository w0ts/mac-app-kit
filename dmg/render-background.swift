// Draws the disk image window's background: title, hint, arrows and labels, at the places layout.py gives.
// Usage: swift dmg/render-background.swift <layout.json> <out-dir>   writes background.png and background@2x.png
import AppKit

struct Layout: Decodable {
    struct Arrow: Decodable { let from, to, y: Double }
    struct Label: Decodable { let text: String; let x, y: Double }
    let title, hint, accent: String
    let width, height: Double
    let arrows: [Arrow]
    let labels: [Label]
}

let args = CommandLine.arguments
guard args.count == 3 else {
    FileHandle.standardError.write(Data("usage: render-background.swift <layout.json> <out-dir>\n".utf8))
    exit(2)
}
let layout = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
let outDir = URL(fileURLWithPath: args[2], isDirectory: true)
let rgb = Int(layout.accent.dropFirst(), radix: 16)!
let accent = NSColor(
    red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255, alpha: 1
)

/// Text centred on `x`, its top `y` points below the top of the image.
func draw(_ text: String, x: Double, y: Double, size: Double, weight: NSFont.Weight, white: Double) {
    let string = NSAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(white: white, alpha: 1),
    ])
    let bounds = string.size()
    string.draw(at: NSPoint(x: x - bounds.width / 2, y: layout.height - y - bounds.height))
}

func draw(_ arrow: Layout.Arrow) {
    let y = layout.height - arrow.y
    let shaft = NSBezierPath()
    shaft.move(to: NSPoint(x: arrow.from, y: y))
    shaft.line(to: NSPoint(x: arrow.to - 12, y: y))
    shaft.lineWidth = 5
    shaft.lineCapStyle = .round
    accent.setStroke()
    shaft.stroke()
    let head = NSBezierPath()
    head.move(to: NSPoint(x: arrow.to, y: y))
    head.line(to: NSPoint(x: arrow.to - 20, y: y + 14))
    head.line(to: NSPoint(x: arrow.to - 20, y: y - 14))
    head.close()
    accent.setFill()
    head.fill()
}

func render(scale: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(layout.width) * scale, pixelsHigh: Int(layout.height) * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: layout.width, height: layout.height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(colors: [NSColor(white: 0.985, alpha: 1), NSColor(white: 0.93, alpha: 1)])!
        .draw(in: NSRect(x: 0, y: 0, width: layout.width, height: layout.height), angle: -90)
    draw(layout.title, x: layout.width / 2, y: 34, size: 20, weight: .semibold, white: 0.15)
    draw(layout.hint, x: layout.width / 2, y: 68, size: 13, weight: .regular, white: 0.40)
    layout.arrows.forEach(draw)
    for label in layout.labels { draw(label.text, x: label.x, y: label.y, size: 13, weight: .medium, white: 0.30) }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try render(scale: 1).write(to: outDir.appendingPathComponent("background.png"))
try render(scale: 2).write(to: outDir.appendingPathComponent("background@2x.png"))
