import Foundation
import CoreGraphics
import ImageIO

@main enum PhotoSnackTests {
    enum Failure: Error { case check(String) }

    static func main() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("PhotoSnack-" + UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }

        func check(_ condition: Bool, _ name: String) throws {
            if !condition { throw Failure.check(name) }
        }

        func png(_ name: String, _ stripes: [CGColor], width: Int = 32) throws -> URL {
            let url = folder.appendingPathComponent(name + ".png")
            guard let context = CGContext(data: nil, width: width * stripes.count, height: 8,
                    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw Failure.check(name) }
            for (i, color) in stripes.enumerated() {
                context.setFillColor(color)
                context.fill(CGRect(x: i * width, y: 0, width: width, height: 8))
            }
            guard let image = context.makeImage(),
                  let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)
            else { throw Failure.check(name) }
            CGImageDestinationAddImage(dest, image, nil)
            try check(CGImageDestinationFinalize(dest), name)
            return url
        }

        let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        let blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        guard let solid = PhotoSnack.color(at: try png("red", [red])),
              let mixed = PhotoSnack.color(at: try png("mixed", [red, blue, blue, blue])),
              let gray = PhotoSnack.color(at: try png("gray", [.black, .white]))
        else { throw Failure.check("missing swatch") }
        for rgb in [solid, mixed, gray] {
            try check((0..<3).allSatisfy { (0...1).contains(rgb[$0]) }, "RGB range")
        }
        try check(solid.x > 0.9 && solid.y < 0.1 && solid.z < 0.1, "red")
        try check(mixed.z > 0.9 && mixed.x < 0.1 && mixed.y < 0.1, "dominant blue")
        try check(gray.min() > 0.3 && gray.max() < 0.85, "monochrome")

        let broken = folder.appendingPathComponent("broken.png")
        try Data("invalid".utf8).write(to: broken)
        let rejected = [try png("clear", [.clear]), try png("wide", [red], width: 16385),
                        broken, folder, URL(string: "https://example.invalid/photo.png")!,
                        URL(string: "file://remote.invalid/photo.png")!]
        for url in rejected {
            try check(PhotoSnack.color(at: url) == nil, url.absoluteString)
        }
        print("Passed · solid, dominant hue, monochrome, transparency, dimensions, corrupt file, folder, remote URLs")
    }
}
