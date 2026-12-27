import Foundation
import CoreGraphics
import ImageIO

/// Call on a background queue. Only the selected swatch leaves this function.
enum PhotoSnack {
    static func color(at url: URL) -> SIMD3<Float>? {
        guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? "") else { return nil }
        return autoreleasepool {
            let file = url.resolvingSymlinksInPath()
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .volumeIsLocalKey, .fileSizeKey]),
                  info.isRegularFile == true, info.volumeIsLocal == true,
                  let size = info.fileSize, (1...32 * 1024 * 1024).contains(size) else { return nil }
            let uncached = [kCGImageSourceShouldCache: false] as CFDictionary
            let formats = ["public.jpeg", "public.png", "public.heic", "public.heif", "public.avif",
                           "public.tiff", "org.webmproject.webp", "com.compuserve.gif", "com.microsoft.bmp"]
            guard let source = CGImageSourceCreateWithURL(file as CFURL, uncached),
                  let type = CGImageSourceGetType(source), formats.contains(type as String),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, uncached) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  (1...16384).contains(width), (1...16384).contains(height),
                  width * height <= 64_000_000 else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 96,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  image.width <= 96, image.height <= 96,
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let canvas = CGContext(data: nil, width: image.width, height: image.height,
                    bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
                  let data = canvas.data else { return nil }
            canvas.setBlendMode(.copy)
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return swatch(data.assumingMemoryBound(to: UInt8.self), count: image.width * image.height)
        }
    }

    private static func swatch(_ data: UnsafePointer<UInt8>, count: Int) -> SIMD3<Float>? {
        // Vote by hue to keep complementary colours from averaging to grey.
        // The fourth component holds each bin's total weight.
        var bins = [SIMD4<Float>](repeating: .zero, count: 24)
        var area: Float = 0, light: Float = 0, coloured: Float = 0
        for i in stride(from: 0, to: count * 4, by: 4) {
            let alpha = Float(data[i + 3])
            guard alpha > 24 else { continue }
            let rgb = SIMD3(Float(data[i]), Float(data[i + 1]), Float(data[i + 2])) / alpha
            let hi = rgb.max(), lo = rgb.min(), delta = hi - lo
            area += alpha
            light += alpha * (hi + lo) * 0.5
            guard delta > 0.075, hi > 0.14 else { continue }
            coloured += alpha
            let hue: Float
            if hi == rgb.x { hue = (rgb.y - rgb.z) / delta }
            else if hi == rgb.y { hue = 2 + (rgb.z - rgb.x) / delta }
            else { hue = 4 + (rgb.x - rgb.y) / delta }
            let bin = Int((hue * 4).rounded() + 24) % 24
            bins[bin] += SIMD4(rgb, 1) * (alpha * (0.18 + delta))
        }
        guard area > 0 else { return nil }
        if coloured < area * 0.025 {
            // Preserve monochrome brightness with a subtle cool tint.
            return SIMD3(0.22, 0.26, 0.34) + SIMD3(0.68, 0.68, 0.65) * (light / area)
        }
        var best = SIMD4<Float>.zero
        for i in bins.indices {
            let nearby = bins[(i + 23) % 24] + bins[(i + 1) % 24]
            let sample = bins[i] + nearby * 0.55
            if sample.w > best.w { best = sample }
        }
        let rgb = SIMD3(best.x, best.y, best.z) / best.w
        let value = min(1, max(rgb.max(), 0.63))
        let chroma = max(0.0001, rgb.max() - rgb.min())
        let saturation = min(1, max(0.5, chroma / max(rgb.max(), 0.001) * 1.14))
        return value * (1 - (rgb.max() - rgb) / chroma * saturation)
    }
}
