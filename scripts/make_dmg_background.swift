import AppKit

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: make_dmg_background.swift <output.png>\n", stderr)
    exit(64)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)

let size = NSSize(width: 640, height: 400)
let image = NSImage(size: size)
image.lockFocus()

let canvas = NSRect(origin: .zero, size: size)
NSGradient(colors: [
    NSColor(calibratedRed: 0.94, green: 0.96, blue: 0.98, alpha: 1),
    NSColor(calibratedRed: 0.88, green: 0.93, blue: 0.95, alpha: 1),
    NSColor(calibratedRed: 0.96, green: 0.95, blue: 0.98, alpha: 1)
])?.draw(in: canvas, angle: -22)

NSColor.white.withAlphaComponent(0.68).setFill()
NSBezierPath(roundedRect: NSRect(x: 54, y: 42, width: 532, height: 268), xRadius: 26, yRadius: 26).fill()

NSColor(calibratedRed: 0.62, green: 0.70, blue: 0.76, alpha: 0.16).setStroke()
let panelStroke = NSBezierPath(roundedRect: NSRect(x: 54.5, y: 42.5, width: 531, height: 267), xRadius: 26, yRadius: 26)
panelStroke.lineWidth = 1
panelStroke.stroke()

let arrowPath = NSBezierPath()
arrowPath.move(to: NSPoint(x: 292, y: 190))
arrowPath.line(to: NSPoint(x: 348, y: 190))
arrowPath.move(to: NSPoint(x: 334, y: 205))
arrowPath.line(to: NSPoint(x: 350, y: 190))
arrowPath.line(to: NSPoint(x: 334, y: 175))
NSColor(calibratedRed: 0.35, green: 0.48, blue: 0.78, alpha: 0.68).setStroke()
arrowPath.lineWidth = 4
arrowPath.lineCapStyle = .round
arrowPath.lineJoinStyle = .round
arrowPath.stroke()

let title = "VibeMeter"
let subtitle = "Drag to install"
let titleAttributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 27, weight: .semibold),
    .foregroundColor: NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.18, alpha: 0.92)
]
let subtitleAttributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 14, weight: .medium),
    .foregroundColor: NSColor(calibratedRed: 0.30, green: 0.36, blue: 0.42, alpha: 0.68)
]

func drawCentered(_ text: String, y: CGFloat, attributes: [NSAttributedString.Key: Any]) {
    let attributed = NSAttributedString(string: text, attributes: attributes)
    let textSize = attributed.size()
    attributed.draw(at: NSPoint(x: (size.width - textSize.width) / 2, y: y))
}

drawCentered(title, y: 326, attributes: titleAttributes)
drawCentered(subtitle, y: 82, attributes: subtitleAttributes)

image.unlockFocus()

guard
    let tiffData = image.tiffRepresentation,
    let bitmap = NSBitmapImageRep(data: tiffData),
    let pngData = bitmap.representation(using: .png, properties: [:])
else {
    fputs("Failed to render DMG background\n", stderr)
    exit(1)
}

try pngData.write(to: outputURL, options: [.atomic])
