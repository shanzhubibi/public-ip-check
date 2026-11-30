import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
    let values = [CGFloat((rgb >> 16) & 255) / 255,
                  CGFloat((rgb >> 8) & 255) / 255,
                  CGFloat(rgb & 255) / 255, alpha]
    return CGColor(colorSpace: colorSpace, components: values)!
}

guard CommandLine.arguments.count == 2,
      let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8,
        bytesPerRow: size * 4, space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ) else {
    fatalError("Usage: swift Assets/RenderIcon.swift path/to/icon.png")
}

context.translateBy(x: 0, y: CGFloat(size))
context.scaleBy(x: 1, y: -1)
context.setAllowsAntialiasing(true)

let tile = CGPath(roundedRect: CGRect(x: 91, y: 77, width: 842, height: 842),
                  cornerWidth: 187, cornerHeight: 187, transform: nil)

context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -13), blur: 23, color: color(0x0A1416, alpha: 0.34))
context.addPath(tile)
context.setFillColor(color(0x182425))
context.fillPath()
context.restoreGState()

context.saveGState()
context.addPath(tile)
context.clip()
let gradient = CGGradient(colorsSpace: colorSpace,
                          colors: [color(0x2A393A), color(0x152123)] as CFArray,
                          locations: [0, 1])!
context.drawLinearGradient(gradient, start: CGPoint(x: 161, y: 107),
                           end: CGPoint(x: 902, y: 916),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
context.restoreGState()

context.setLineCap(.round)
context.setLineJoin(.round)
context.setLineWidth(55)
context.setStrokeColor(color(0xF3F7F6))
context.move(to: CGPoint(x: 591, y: 321))
context.addLine(to: CGPoint(x: 395, y: 321))
context.addQuadCurve(to: CGPoint(x: 319, y: 397), control: CGPoint(x: 319, y: 321))
context.addLine(to: CGPoint(x: 319, y: 599))
context.addQuadCurve(to: CGPoint(x: 395, y: 675), control: CGPoint(x: 319, y: 675))
context.addLine(to: CGPoint(x: 591, y: 675))
context.strokePath()

context.setLineWidth(57)
context.setStrokeColor(color(0xA9E8D7))
context.move(to: CGPoint(x: 435, y: 498))
context.addLine(to: CGPoint(x: 709, y: 498))
context.move(to: CGPoint(x: 634, y: 423))
context.addLine(to: CGPoint(x: 709, y: 498))
context.addLine(to: CGPoint(x: 634, y: 573))
context.strokePath()

let destination = URL(fileURLWithPath: CommandLine.arguments[1])
guard let image = context.makeImage(),
      let writer = CGImageDestinationCreateWithURL(destination as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    fatalError("Could not create icon image")
}
CGImageDestinationAddImage(writer, image, nil)
precondition(CGImageDestinationFinalize(writer), "Could not write icon")
