import CoreImage
import Foundation
import ImageIO
import libwebp
import Vision

/// 圖片檢視器右鍵功能用的本機影像處理：辨識文字（給翻譯用）、摳出主體、轉成貼圖。全部在本機算，不上傳
enum ImageTools {
    /// 讀檔並套用 EXIF 方向；maxPixel 限制最長邊，避免超大圖吃光記憶體
    static func load(path: String, maxPixel: Int = 4096) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary)
    }

    /// 圖片裡的文字（由上到下一行一行）；沒有文字回傳 nil
    static func recognizeText(path: String) async -> String? {
        await Task.detached(priority: .userInitiated) {
            guard let image = load(path: path) else { return nil }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["zh-Hant", "zh-Hans", "en-US", "ja-JP", "ko-KR"]
            try? VNImageRequestHandler(cgImage: image).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return lines.isEmpty ? nil : lines.joined(separator: "\n")
        }.value
    }

    /// 摳出主體（去背、裁到主體範圍）；找不到主體回傳 nil
    static func subject(path: String) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            guard let image = load(path: path) else { return nil }
            let handler = VNImageRequestHandler(cgImage: image)
            let request = VNGenerateForegroundInstanceMaskRequest()
            try? handler.perform([request])
            guard let result = request.results?.first, !result.allInstances.isEmpty,
                  let buffer = try? result.generateMaskedImage(
                    ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: true
                  ) else { return nil }
            let ci = CIImage(cvPixelBuffer: buffer)
            return CIContext().createCGImage(ci, from: ci.extent)
        }.value
    }

    struct StickerFile {
        let url: URL
        let width: Int
        let height: Int
    }

    /// 轉成 Telegram 靜態貼圖：WebP、最長邊剛好 512，寫到暫存資料夾
    static func makeSticker(from image: CGImage) async -> StickerFile? {
        await Task.detached(priority: .userInitiated) {
            let scale = 512 / CGFloat(max(image.width, image.height, 1))
            let w = max(1, Int((CGFloat(image.width) * scale).rounded()))
            let h = max(1, Int((CGFloat(image.height) * scale).rounded()))
            var pixels = [UInt8](repeating: 0, count: w * h * 4)
            let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
                guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
                ctx.interpolationQuality = .high
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard drawn else { return nil }
            // CoreGraphics 給的是預乘 alpha，WebP 要未預乘的，否則去背邊緣會變黑
            for i in stride(from: 0, to: pixels.count, by: 4) {
                let a = Int(pixels[i + 3])
                guard a > 0, a < 255 else { continue }
                for c in i..<(i + 3) { pixels[c] = UInt8(min(255, (Int(pixels[c]) * 255 + a / 2) / a)) }
            }
            var out: UnsafeMutablePointer<UInt8>?
            let size = WebPEncodeRGBA(pixels, Int32(w), Int32(h), Int32(w * 4), 85, &out)
            guard size > 0, let out else { return nil }
            defer { WebPFree(out) }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("sticker-\(UUID().uuidString).webp")
            do { try Data(bytes: out, count: size).write(to: url) } catch { return nil }
            return StickerFile(url: url, width: w, height: h)
        }.value
    }
}
