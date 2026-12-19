import AppKit
import CoreGraphics
import Foundation

private enum IconError: Error {
    case colorSpace, bitmap, encoding
}

private func color(_ hex: UInt32, opacity: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 255) / 255,
        green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255,
        alpha: opacity
    )
}

private func gradient(
    in space: CGColorSpace, colors: [NSColor], locations: [CGFloat]
) -> CGGradient? {
    CGGradient(colorsSpace: space, colors: colors.map(\.cgColor) as CFArray, locations: locations)
}

private func drawTile(in context: CGContext, space: CGColorSpace) {
    let bounds = CGRect(x: 12, y: 14, width: 104, height: 104)
    let tile = CGPath(roundedRect: bounds, cornerWidth: 23, cornerHeight: 23, transform: nil)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -3), blur: 5, color: color(0, opacity: 0.36).cgColor)
    context.setFillColor(color(0x292421).cgColor)
    context.addPath(tile)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(tile)
    context.clip()
    if let halo = gradient(in: space, colors: [
        color(0x514235), color(0x514235, opacity: 0),
    ], locations: [0, 1]) {
        let center = CGPoint(x: 43, y: 96)
        context.drawRadialGradient(
            halo, startCenter: center, startRadius: 0, endCenter: center, endRadius: 86, options: []
        )
    }
    if let daylight = gradient(in: space, colors: [
        color(0xFFE4BD, opacity: 0),
        color(0xFFE4BD, opacity: 0.04),
        color(0xFFE4BD, opacity: 0.16),
        color(0xFFE4BD, opacity: 0.03),
        color(0xFFE4BD, opacity: 0),
    ], locations: [0, 0.24, 0.51, 0.78, 1]) {
        context.translateBy(x: 49, y: 89)
        context.rotate(by: .pi / 5.5)
        context.drawLinearGradient(
            daylight, start: CGPoint(x: -15, y: 0), end: CGPoint(x: 15, y: 0), options: []
        )
    }
    context.restoreGState()

    context.setLineWidth(1)
    context.setStrokeColor(color(0xFFF3E3, opacity: 0.20).cgColor)
    context.addPath(CGPath(
        roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: 22.25, cornerHeight: 22.25,
        transform: nil
    ))
    context.strokePath()
}

private func drawPane(
    in context: CGContext, space: CGColorSpace, center: CGPoint, angle: CGFloat, front: Bool, small: Bool
) {
    context.saveGState()
    context.translateBy(x: center.x, y: center.y)
    context.rotate(by: angle)

    let bounds = CGRect(x: -29.5, y: -34, width: 59, height: 68)
    let pane = CGPath(roundedRect: bounds, cornerWidth: 14, cornerHeight: 14, transform: nil)
    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -4), blur: 5, color: color(0, opacity: front ? 0.32 : 0.19).cgColor
    )
    context.setFillColor(color(front ? 0xB19276 : 0x795D49).cgColor)
    context.addPath(pane)
    context.fillPath()
    context.restoreGState()

    let shades = front ? [color(0xEEE2CC), color(0xD9C3A5), color(0xB19276)]
        : [color(0xBEA283), color(0x987B62), color(0x795D49)]
    if let glass = gradient(in: space, colors: shades, locations: [0, 0.5, 1]) {
        context.saveGState()
        context.addPath(pane)
        context.clip()
        context.drawLinearGradient(
            glass, start: CGPoint(x: -25, y: 31), end: CGPoint(x: 25, y: -31),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        context.restoreGState()
    }

    context.setLineWidth(small ? 2.6 : 1.25)
    context.setStrokeColor(color(0xF7EFE5, opacity: front ? 0.76 : 0.44).cgColor)
    context.addPath(pane)
    context.strokePath()

    if front { drawChecklist(in: context, small: small) }
    context.restoreGState()
}

private func drawChecklist(in context: CGContext, small: Bool) {
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.setLineWidth(small ? 6.4 : 4.8)
    context.setStrokeColor(color(0x33271E).cgColor)
    context.move(to: CGPoint(x: -20, y: 1))
    context.addLine(to: CGPoint(x: -14, y: -5))
    context.addLine(to: CGPoint(x: -4, y: 8))
    context.strokePath()

    context.setLineWidth(small ? 5.2 : 3.8)
    context.setStrokeColor(color(0x33271E, opacity: 0.81).cgColor)
    context.move(to: CGPoint(x: 5, y: 0))
    context.addLine(to: CGPoint(x: 20, y: 0))
    context.strokePath()
}

private func pngIcon(pixelSize: Int) throws -> Data {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw IconError.colorSpace }
    guard let context = CGContext(
        data: nil, width: pixelSize, height: pixelSize, bitsPerComponent: 8,
        bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { throw IconError.bitmap }

    let scale = CGFloat(pixelSize) / 128
    context.scaleBy(x: scale, y: scale)
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)
    drawTile(in: context, space: space)
    let small = pixelSize <= 32
    drawPane(in: context, space: space, center: CGPoint(x: 72, y: 72), angle: .pi / 18, front: false, small: small)
    drawPane(in: context, space: space, center: CGPoint(x: 57, y: 63), angle: 0, front: true, small: small)

    guard let image = context.makeImage(),
          let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw IconError.encoding
    }
    return data
}

private func appendLength(_ length: Int, to data: inout Data) {
    let word = UInt32(length).bigEndian
    withUnsafeBytes(of: word) { data.append(contentsOf: $0) }
}

private func writeICNS(_ chunks: Data, to url: URL) throws {
    var icon = Data("icns".utf8)
    appendLength(chunks.count + 8, to: &icon)
    icon.append(chunks)
    try icon.write(to: url, options: .atomic)
}

guard (2...3).contains(CommandLine.arguments.count) else {
    FileHandle.standardError.write(Data("Usage: MakeAppIcon <iconsetDirectory> [icnsFile]\n".utf8))
    exit(64)
}

do {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let icnsOutput = CommandLine.arguments.dropFirst(2).first.map { URL(fileURLWithPath: $0) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let iconTypes = [
        (16, "icp4", "ic11"),
        (32, "icp5", "ic12"),
        (128, "ic07", "ic13"),
        (256, "ic08", "ic14"),
        (512, "ic09", "ic10"),
    ]
    var chunks = Data()
    for (size, standardType, retinaType) in iconTypes {
        for (scale, type) in [(1, standardType), (2, retinaType)] {
            let suffix = scale == 2 ? "@2x" : ""
            let output = directory.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
            let image = try pngIcon(pixelSize: size * scale)
            try image.write(to: output, options: .atomic)
            if icnsOutput != nil {
                chunks.append(contentsOf: type.utf8)
                appendLength(image.count + 8, to: &chunks)
                chunks.append(image)
            }
        }
    }
    if let icnsOutput { try writeICNS(chunks, to: icnsOutput) }
} catch {
    FileHandle.standardError.write(Data("Could not generate the Chenye icon set.\n".utf8))
    exit(1)
}
