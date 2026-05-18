#!/usr/bin/env swift

import AppKit
import Foundation

struct SceneCopy: Decodable {
    let title: String
    let subtitle: String
}

struct MarketingScene: Decodable {
    let id: String
    let fallbackSystemName: String
    private let colorHexValues: [String]
    let copy: [String: SceneCopy]

    var colors: [NSColor] {
        let parsed = colorHexValues.map(hex)
        return parsed.isEmpty ? [hex("#6610F2"), hex("#FF0A7A"), hex("#FF493D")] : parsed
    }

    func color(at index: Int) -> NSColor {
        let palette = colors
        return palette[index % palette.count]
    }

    func copy(for locale: String) -> SceneCopy {
        copy[locale]
            ?? copy["en-US"]
            ?? copy["vi"]
            ?? copy.values.first
            ?? SceneCopy(title: "App Studio", subtitle: "Create polished App Store screenshots.")
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case fallbackSystemName
        case colors
        case copy
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        fallbackSystemName = try container.decode(String.self, forKey: .fallbackSystemName)
        colorHexValues = try container.decode([String].self, forKey: .colors)
        copy = try container.decode([String: SceneCopy].self, forKey: .copy)
    }
}

struct CanvasConfig: Decodable {
    let width: Double
    let height: Double

    var size: CGSize {
        CGSize(width: width, height: height)
    }
}

struct AppConfig: Decodable {
    let name: String
    let iconPath: String
}

struct MarketingConfig: Decodable {
    let canvas: CanvasConfig
    let app: AppConfig
    let rawScreenshotsDirectory: String
    let outputDirectory: String
    let locales: [String]
    let scenes: [MarketingScene]
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let configArgument = CommandLine.arguments.dropFirst().first ?? "fastlane/marketing_config.json"
let configURL = resolve(configArgument)
let config = try JSONDecoder().decode(MarketingConfig.self, from: Data(contentsOf: configURL))
let rawRoot = resolve(config.rawScreenshotsDirectory)
let outputRoot = resolve(config.outputDirectory)
let iconURL = resolve(config.app.iconPath)
let canvasSize = config.canvas.size
let appDisplayName = config.app.name

try? FileManager.default.removeItem(at: outputRoot)
try FileManager.default.createDirectory(at: outputRoot, withIntermediateDirectories: true)

let rawScreenshots = loadRawScreenshots()
for locale in config.locales {
    let localeOutput = outputRoot.appendingPathComponent(locale)
    try FileManager.default.createDirectory(at: localeOutput, withIntermediateDirectories: true)

    for scene in config.scenes {
        let screenshot = rawScreenshots[scene.id]
        let rendered = render(scene: scene, locale: locale, screenshot: screenshot)
        let outputURL = localeOutput.appendingPathComponent("\(scene.id).png")
        try save(rendered, to: outputURL)
    }
}

print("Generated marketing screenshots: \(outputRoot.path)")

func loadRawScreenshots() -> [String: NSImage] {
    let fileManager = FileManager.default
    guard let enumerator = fileManager.enumerator(at: rawRoot, includingPropertiesForKeys: nil) else {
        return [:]
    }

    var screenshots: [String: NSImage] = [:]
    for case let url as URL in enumerator where url.pathExtension.lowercased() == "png" {
        let id = url.deletingPathExtension().lastPathComponent
        if screenshots[id] == nil, let image = NSImage(contentsOf: url) {
            screenshots[id] = image
        }
    }
    return screenshots
}

func render(scene: MarketingScene, locale: String, screenshot: NSImage?) -> NSBitmapImageRep {
    let width = Int(canvasSize.width)
    let height = Int(canvasSize.height)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    guard let context = NSGraphicsContext.current?.cgContext else {
        fatalError("Could not create drawing context")
    }

    drawBackground(context: context, scene: scene)
    drawDecorations(context: context, scene: scene)
    drawHeader(scene: scene, locale: locale)
    drawDevice(scene: scene, screenshot: screenshot)

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func drawBackground(context: CGContext, scene: MarketingScene) {
    let rect = CGRect(origin: .zero, size: canvasSize)
    let palette = scene.colors
    let locations = gradientLocations(for: palette.count)
    let gradient = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: palette.map { $0.cgColor } as CFArray,
        locations: locations
    )!
    context.drawLinearGradient(
        gradient,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: []
    )

    NSColor.black.withAlphaComponent(0.34).setFill()
    rect.fill()

    drawRadialGlow(center: pointFromTop(x: 220, y: 588), radius: 620, color: hex("#1BEAFF").withAlphaComponent(0.28))
    drawRadialGlow(center: pointFromTop(x: 1120, y: 408), radius: 760, color: hex("#FF1A85").withAlphaComponent(0.34))
    drawRadialGlow(center: pointFromTop(x: 1030, y: 2448), radius: 720, color: hex("#7C2BFF").withAlphaComponent(0.26))
}

func drawDecorations(context: CGContext, scene: MarketingScene) {
    context.saveGState()
    context.setLineCap(.round)

    let center = pointFromTop(x: 1050, y: 728)
    for index in 0..<34 {
        let angle = CGFloat(index) / 34.0 * CGFloat.pi * 2
        let length = CGFloat(42 + (index % 5) * 22)
        let radius: CGFloat = 250
        let start = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        let end = CGPoint(x: center.x + cos(angle) * (radius + length), y: center.y + sin(angle) * (radius + length))
        scene.color(at: index).withAlphaComponent(0.24).setStroke()
        context.setLineWidth(10)
        context.move(to: start)
        context.addLine(to: end)
        context.strokePath()
    }

    for index in 0..<22 {
        let x = CGFloat(index) * 72 - 80
        let height = CGFloat(70 + (index % 6) * 38)
        let rect = CGRect(x: x, y: 475, width: 12, height: height)
        scene.color(at: index + 1).withAlphaComponent(0.24).setFill()
        rounded(rect, radius: 6).fill()
    }

    context.restoreGState()
}

func drawHeader(scene: MarketingScene, locale: String) {
    let copy = scene.copy(for: locale)
    let topY: CGFloat = 176

    if let icon = NSImage(contentsOf: iconURL) {
        drawImage(icon, in: rectFromTop(x: 96, y: topY, width: 136, height: 136), radius: 31)
    }

    pill(appDisplayName, rect: rectFromTop(x: 256, y: topY + 25, width: 430, height: 58), colors: scene.colors)

    drawText(
        copy.title,
        rect: rectFromTop(x: 96, y: topY + 190, width: 1128, height: 220),
        font: .systemFont(ofSize: 78, weight: .heavy),
        color: .white,
        alignment: .left,
        lineHeight: 0.94
    )

    drawText(
        copy.subtitle,
        rect: rectFromTop(x: 100, y: topY + 384, width: 1032, height: 132),
        font: .systemFont(ofSize: 36, weight: .semibold),
        color: NSColor.white.withAlphaComponent(0.76),
        alignment: .left,
        lineHeight: 1.08
    )
}

func drawDevice(scene: MarketingScene, screenshot: NSImage?) {
    let phoneRect = rectFromTop(x: 246, y: 690, width: 828, height: 1798)
    let shadowRect = phoneRect.offsetBy(dx: 0, dy: -26)

    NSColor.black.withAlphaComponent(0.38).setFill()
    rounded(shadowRect, radius: 92).fill()

    NSColor.black.withAlphaComponent(0.92).setFill()
    rounded(phoneRect, radius: 92).fill()

    let screenRect = phoneRect.insetBy(dx: 28, dy: 28)
    if let screenshot {
        drawImage(screenshot, in: screenRect, radius: 70)
    } else {
        drawFallbackScreen(scene: scene, in: screenRect)
    }

    NSColor.white.withAlphaComponent(0.14).setStroke()
    let frameStroke = rounded(phoneRect, radius: 92)
    frameStroke.lineWidth = 3
    frameStroke.stroke()

    NSColor.black.withAlphaComponent(0.86).setFill()
    rounded(CGRect(x: phoneRect.midX - 128, y: phoneRect.maxY - 68, width: 256, height: 44), radius: 22).fill()
}

func drawFallbackScreen(scene: MarketingScene, in rect: CGRect) {
    rounded(rect, radius: 70).addClip()
    NSGradient(colors: [hex("#110025"), hex("#250035"), hex("#05000C")])!.draw(in: rect, angle: -45)

    drawRadialGlow(center: CGPoint(x: rect.midX, y: rect.midY), radius: 390, color: scene.color(at: 1).withAlphaComponent(0.28))

    let center = CGPoint(x: rect.midX, y: rect.midY - 20)
    for index in 0..<72 {
        let angle = CGFloat(index) / 72.0 * CGFloat.pi * 2
        let pulse = CGFloat(0.45 + 0.55 * abs(sin(Double(index) * 0.37)))
        let inner: CGFloat = 180
        let outer = inner + 84 + pulse * 92
        let start = CGPoint(x: center.x + cos(angle) * inner, y: center.y + sin(angle) * inner)
        let end = CGPoint(x: center.x + cos(angle) * outer, y: center.y + sin(angle) * outer)
        scene.color(at: index).setStroke()
        NSBezierPath.strokeLine(from: start, to: end, width: 10)
    }

    NSColor.black.withAlphaComponent(0.56).setFill()
    rounded(CGRect(x: center.x - 128, y: center.y - 128, width: 256, height: 256), radius: 128).fill()
    drawSymbol(scene.fallbackSystemName, rect: CGRect(x: center.x - 54, y: center.y - 54, width: 108, height: 108), color: .white)
}

func drawSymbol(_ name: String, rect: CGRect, color: NSColor) {
    if #available(macOS 11.0, *), let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) {
        let config = NSImage.SymbolConfiguration(pointSize: rect.height * 0.78, weight: .bold)
        let symbol = image.withSymbolConfiguration(config) ?? image
        color.set()
        symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
    }
}

func drawText(
    _ text: String,
    rect: CGRect,
    font: NSFont,
    color: NSColor,
    alignment: NSTextAlignment,
    lineHeight: CGFloat
) {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    paragraph.lineBreakMode = .byWordWrapping
    paragraph.lineHeightMultiple = lineHeight

    let attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: paragraph
    ]
    NSAttributedString(string: text, attributes: attributes).draw(in: rect)
}

func pill(_ text: String, rect: CGRect, colors: [NSColor]) {
    NSColor.white.withAlphaComponent(0.12).setFill()
    rounded(rect, radius: rect.height / 2).fill()

    let dotSize: CGFloat = 14
    for (index, color) in colors.enumerated() {
        color.setFill()
        CGRect(x: rect.minX + 28 + CGFloat(index) * 24, y: rect.midY - dotSize / 2, width: dotSize, height: dotSize).fillEllipse()
    }

    drawText(
        text,
        rect: CGRect(x: rect.minX + 118, y: rect.minY + 12, width: rect.width - 142, height: rect.height - 14),
        font: .systemFont(ofSize: 25, weight: .bold),
        color: .white.withAlphaComponent(0.88),
        alignment: .left,
        lineHeight: 1
    )
}

func drawImage(_ image: NSImage, in rect: CGRect, radius: CGFloat) {
    NSGraphicsContext.saveGraphicsState()
    rounded(rect, radius: radius).addClip()

    let imageSize = image.size
    let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
    let drawSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    let drawRect = CGRect(
        x: rect.midX - drawSize.width / 2,
        y: rect.midY - drawSize.height / 2,
        width: drawSize.width,
        height: drawSize.height
    )
    image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)

    NSGraphicsContext.restoreGraphicsState()
}

func drawRadialGlow(center: CGPoint, radius: CGFloat, color: NSColor) {
    let colors = [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    NSGraphicsContext.current?.cgContext.drawRadialGradient(
        gradient,
        startCenter: center,
        startRadius: 0,
        endCenter: center,
        endRadius: radius,
        options: []
    )
}

func rounded(_ rect: CGRect, radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
}

func rectFromTop(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
    CGRect(x: x, y: canvasSize.height - y - height, width: width, height: height)
}

func pointFromTop(x: CGFloat, y: CGFloat) -> CGPoint {
    CGPoint(x: x, y: canvasSize.height - y)
}

func save(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "MarketingScreenshots", code: 1)
    }
    try data.write(to: url)
}

func resolve(_ path: String) -> URL {
    let expanded = NSString(string: path).expandingTildeInPath
    if expanded.hasPrefix("/") {
        return URL(fileURLWithPath: expanded)
    }
    return root.appendingPathComponent(expanded)
}

func gradientLocations(for colorCount: Int) -> [CGFloat] {
    guard colorCount > 1 else { return [0] }
    return (0..<colorCount).map { CGFloat($0) / CGFloat(colorCount - 1) }
}

func hex(_ value: String) -> NSColor {
    var string = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if string.hasPrefix("#") { string.removeFirst() }
    let scanner = Scanner(string: string)
    var number: UInt64 = 0
    scanner.scanHexInt64(&number)
    return NSColor(
        red: CGFloat((number >> 16) & 0xff) / 255,
        green: CGFloat((number >> 8) & 0xff) / 255,
        blue: CGFloat(number & 0xff) / 255,
        alpha: 1
    )
}

extension CGRect {
    func fill() {
        NSBezierPath(rect: self).fill()
    }

    func fillEllipse() {
        NSBezierPath(ovalIn: self).fill()
    }
}

extension NSBezierPath {
    static func strokeLine(from start: CGPoint, to end: CGPoint, width: CGFloat) {
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineWidth = width
        path.move(to: start)
        path.line(to: end)
        path.stroke()
    }
}
