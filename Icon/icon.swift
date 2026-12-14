// Draws the app icon: swift Icon/icon.swift
// One bar that is also a server, with its light and its load. Writes Icon/AppIcon.icns and docs/icon.png.
import AppKit
import SwiftUI

extension Color {
    init(hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}

func down(_ colors: Color...) -> LinearGradient { LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom) }

struct Bar: View {
    /// Below 64 pixels fine details disappear, so everything is bolder there.
    let isSmall: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isSmall ? 120 : 104, style: .continuous)
        shape.fill(down(Color(hex: 0xEF9470), Color(hex: 0xDA7450), Color(hex: 0xC45A37)))
            .overlay(shape.strokeBorder(down(.white.opacity(0.6), .white.opacity(0.05)), lineWidth: 5))
            .overlay(alignment: .leading) { light.padding(.leading, isSmall ? 76 : 78) }
            .overlay(alignment: .trailing) { load.padding(.trailing, isSmall ? 84 : 86) }
            .frame(width: isSmall ? 690 : 628, height: isSmall ? 312 : 256)
            .compositingGroup()
            .shadow(color: Color(hex: 0xB34E2E).opacity(0.22), radius: 10, y: 8)
            .shadow(color: Color(hex: 0xB34E2E).opacity(0.38), radius: 44, y: 34)
    }

    private var light: some View {
        Circle().fill(.white).frame(width: isSmall ? 136 : 100)
            .shadow(color: .white.opacity(0.9), radius: isSmall ? 0 : 24)
    }

    private var load: some View {
        HStack(spacing: isSmall ? 42 : 32) {
            ForEach(isSmall ? [100.0, 172, 136] : [74.0, 128, 98], id: \.self) { height in
                Capsule().fill(.white.opacity(0.95)).frame(width: isSmall ? 50 : 34, height: height)
            }
        }
    }
}

/// On Apple's grid: 824 of 1024 points, the rest is room for the shadow.
struct Icon: View {
    let isSmall: Bool
    private let shape = RoundedRectangle(cornerRadius: 186, style: .continuous)

    var body: some View {
        shape.fill(down(.white, Color(hex: 0xFBF8F3), Color(hex: 0xEFE7DB)))
            .overlay { Bar(isSmall: isSmall) }
            .clipShape(shape)
            // Keeps the edge visible on a white window.
            .overlay(shape.strokeBorder(down(Color(hex: 0xE6DED1), Color(hex: 0xD3C8B7)), lineWidth: isSmall ? 16 : 5))
            .compositingGroup()
            .shadow(color: .black.opacity(0.26), radius: 15, y: 11)
            .frame(width: 824, height: 824)
            .frame(width: 1024, height: 1024)
    }
}

@MainActor func png(_ pixels: Int) -> Data {
    let size = Double(pixels)
    let renderer = ImageRenderer(content: Icon(isSmall: pixels < 64).scaleEffect(size / 1024).frame(width: size, height: size))
    return NSBitmapImageRep(cgImage: renderer.cgImage!).representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appending(path: "AppIcon.iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try MainActor.assumeIsolated { png(size) }.write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try MainActor.assumeIsolated { png(size * 2) }.write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
try MainActor.assumeIsolated { png(256) }.write(to: URL(filePath: "docs/icon.png"))
let iconutil = try Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", "-o", "Icon/AppIcon.icns", set.path()])
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(iconutil.terminationStatus)
