#!/usr/bin/env swift
import AppKit
import Foundation

// Renders the app icon set, then leaves iconutil to package it.
// Run via build.sh; output goes to the path given as argv[1].

let outputDirectory = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "./AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outputDirectory, withIntermediateDirectories: true)

func drawIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    guard let context = NSGraphicsContext.current?.cgContext else { image.unlockFocus(); return image }

    let rect = CGRect(x: 0, y: 0, width: size, height: size)
    let inset = size * 0.06
    let body = rect.insetBy(dx: inset, dy: inset)
    let radius = size * 0.22

    // Rounded-square backdrop with a cool-to-warm gradient.
    let path = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)
    context.saveGState()
    context.addPath(path)
    context.clip()
    let colors = [
        NSColor(calibratedRed: 0.11, green: 0.13, blue: 0.20, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.10, alpha: 1).cgColor,
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
        context.drawLinearGradient(gradient,
                                   start: CGPoint(x: 0, y: size),
                                   end: CGPoint(x: size, y: 0),
                                   options: [])
    }

    // A rising bar chart, the clearest single read of "system monitor".
    let barCount = 5
    let heights: [CGFloat] = [0.26, 0.44, 0.34, 0.62, 0.80]
    let hues: [NSColor] = [
        NSColor(calibratedRed: 0.30, green: 0.78, blue: 0.55, alpha: 1),
        NSColor(calibratedRed: 0.35, green: 0.74, blue: 0.85, alpha: 1),
        NSColor(calibratedRed: 0.42, green: 0.62, blue: 0.95, alpha: 1),
        NSColor(calibratedRed: 0.98, green: 0.72, blue: 0.30, alpha: 1),
        NSColor(calibratedRed: 0.95, green: 0.42, blue: 0.38, alpha: 1),
    ]

    let chart = body.insetBy(dx: size * 0.17, dy: size * 0.19)
    let gap = chart.width * 0.06
    let barWidth = (chart.width - gap * CGFloat(barCount - 1)) / CGFloat(barCount)

    for index in 0..<barCount {
        let barHeight = chart.height * heights[index]
        let bar = CGRect(x: chart.minX + CGFloat(index) * (barWidth + gap),
                         y: chart.minY,
                         width: barWidth,
                         height: barHeight)
        context.setFillColor(hues[index].cgColor)
        context.addPath(CGPath(roundedRect: bar,
                               cornerWidth: barWidth * 0.32,
                               cornerHeight: barWidth * 0.32,
                               transform: nil))
        context.fillPath()
    }
    context.restoreGState()

    image.unlockFocus()
    return image
}

let variants: [(name: String, pixels: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]

for variant in variants {
    let image = drawIcon(size: CGFloat(variant.pixels))
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:]) else { continue }
    try? png.write(to: URL(fileURLWithPath: "\(outputDirectory)/\(variant.name).png"))
}

print("icon set written to \(outputDirectory)")
