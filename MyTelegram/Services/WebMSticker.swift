import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// D2：Telegram 影片貼圖（WebM／VP9，透明度放在 BlockAdditional 的第二條 VP9 串流）。
/// macOS 的 AVFoundation 打不開 WebM、WebKit 播 VP9 會丟掉透明度，
/// 所以自己拆 WebM（EBML），用 VideoToolbox 的 VP9 解碼器解兩條串流，再合成帶透明的畫面。
struct WebMVideo {
    struct Frame {
        let time: Double      // 秒
        let data: Data        // 彩色 VP9 影格
        let alpha: Data?      // 透明度 VP9 影格（沒有就不透明）
    }
    var width = 0
    var height = 0
    var frames: [Frame] = []
    var duration: Double = 0

    // MARK: - EBML／Matroska 解析（只處理貼圖會用到的部分）

    static func parse(_ data: Data) -> WebMVideo? {
        let b = [UInt8](data)
        var v = WebMVideo()
        var i = 0
        var timecodeScale = 1_000_000.0 // ns
        var clusterTime = 0.0
        var videoTrack: UInt64 = 1
        var defaultDuration = 0.0
        // 目前 BlockGroup 裡的 Block（等 BlockAdditional）
        var pendingBlock: (time: Double, data: Data)?
        var pendingAlpha: Data?

        func flushPending() {
            if let p = pendingBlock { v.frames.append(.init(time: p.time, data: p.data, alpha: pendingAlpha)) }
            pendingBlock = nil
            pendingAlpha = nil
        }

        func readID() -> UInt32? {
            guard i < b.count else { return nil }
            let first = b[i]
            var len = 1
            while len <= 4 && first & (0x80 >> (len - 1)) == 0 { len += 1 }
            guard len <= 4, i + len <= b.count else { return nil }
            var id: UInt32 = 0
            for k in 0..<len { id = id << 8 | UInt32(b[i + k]) }
            i += len
            return id
        }

        /// 長度：nil = 未知長度（全為 1）
        func readSize() -> UInt64?? {
            guard i < b.count else { return .none }
            let first = b[i]
            var len = 1
            while len <= 8 && first & (0x80 >> (len - 1)) == 0 { len += 1 }
            guard len <= 8, i + len <= b.count else { return .none }
            var value = UInt64(first & (0xFF >> len))
            var allOnes = value == UInt64(0xFF >> len)
            for k in 1..<len {
                value = value << 8 | UInt64(b[i + k])
                if b[i + k] != 0xFF { allOnes = false }
            }
            i += len
            return .some(allOnes ? nil : value)
        }

        func uint(_ start: Int, _ len: Int) -> UInt64 {
            var r: UInt64 = 0
            for k in 0..<len { r = r << 8 | UInt64(b[start + k]) }
            return r
        }

        func float(_ start: Int, _ len: Int) -> Double {
            if len == 4 { return Double(Float(bitPattern: UInt32(uint(start, 4)))) }
            if len == 8 { return Double(bitPattern: uint(start, 8)) }
            return 0
        }

        /// Block／SimpleBlock 內容：track（VINT）、相對時間（int16）、flags、影格資料
        func parseBlock(_ start: Int, _ len: Int) -> (track: UInt64, time: Double, data: Data)? {
            guard len > 4 else { return nil }
            let first = b[start]
            var tl = 1
            while tl <= 8 && first & (0x80 >> (tl - 1)) == 0 { tl += 1 }
            guard tl <= 8 else { return nil }
            var track = UInt64(first & (0xFF >> tl))
            for k in 1..<tl { track = track << 8 | UInt64(b[start + k]) }
            let rel = Int16(bitPattern: UInt16(b[start + tl]) << 8 | UInt16(b[start + tl + 1]))
            let flags = b[start + tl + 2]
            guard flags & 0x06 == 0 else { return nil } // 有 lacing：影片貼圖不會用到
            let ds = start + tl + 3
            let t = (clusterTime + Double(rel)) * timecodeScale / 1e9
            return (track, t, Data(b[ds..<(start + len)]))
        }

        // 這些容器元素直接「走進去」讀子元素（不跳過），未知長度也能處理
        let masters: Set<UInt32> = [0x18538067, 0x1549A966, 0x1654AE6B, 0xAE, 0xE0, 0x1F43B675, 0xA0, 0x75A1, 0xA6]
        var trackNumber: UInt64 = 0
        var trackType: UInt64 = 0

        while i < b.count {
            guard let id = readID(), let sizeOpt = readSize() else { break }
            if masters.contains(id) {
                if id == 0xA0 || id == 0x1F43B675 { flushPending() }
                if id == 0xAE { trackNumber = 0; trackType = 0 }
                continue
            }
            guard let size = sizeOpt, i + Int(size) <= b.count else { break }
            let start = i, len = Int(size)
            switch id {
            case 0x2AD7B1: timecodeScale = Double(uint(start, len))
            case 0x4489: v.duration = float(start, len) * timecodeScale / 1e9
            case 0xD7: trackNumber = uint(start, len)
            case 0x83:
                trackType = uint(start, len)
                if trackType == 1 { videoTrack = trackNumber }
            case 0x23E383: defaultDuration = Double(uint(start, len)) / 1e9
            case 0xB0: v.width = Int(uint(start, len))
            case 0xBA: v.height = Int(uint(start, len))
            case 0xE7: clusterTime = Double(uint(start, len))
            case 0xA3: // SimpleBlock
                flushPending()
                if let blk = parseBlock(start, len), blk.track == videoTrack {
                    v.frames.append(.init(time: blk.time, data: blk.data, alpha: nil))
                }
            case 0xA1: // Block（在 BlockGroup 裡）
                flushPending()
                if let blk = parseBlock(start, len), blk.track == videoTrack {
                    pendingBlock = (blk.time, blk.data)
                }
            case 0xA5: // BlockAdditional（BlockAddID 1 = 透明度）
                if pendingBlock != nil { pendingAlpha = Data(b[start..<(start + len)]) }
            default: break
            }
            i = start + len
        }
        flushPending()
        guard v.width > 0, v.height > 0, !v.frames.isEmpty else { return nil }
        v.frames.sort { $0.time < $1.time }
        if v.duration <= 0 {
            let last = v.frames.last!.time
            v.duration = last + (defaultDuration > 0 ? defaultDuration : 1.0 / 30)
        }
        return v
    }
}

// MARK: - VideoToolbox VP9 解碼

final class VP9Decoder {
    private var session: VTDecompressionSession?
    private let format: CMVideoFormatDescription

    init?(width: Int, height: Int, alphaPlane: Bool) {
        VTRegisterSupplementalVideoDecoderIfAvailable(kCMVideoCodecType_VP9)
        // vpcC：version 1、profile 0、level 10、8-bit 4:2:0、BT.709
        let vpcC = Data([1, 0, 0, 0, 0, 10, 0x82, 1, 1, 1, 0, 0])
        let ext: [CFString: Any] = [
            kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: ["vpcC": vpcC],
        ]
        var fmt: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCMVideoCodecType_VP9,
                                             width: Int32(width), height: Int32(height),
                                             extensions: ext as CFDictionary, formatDescriptionOut: &fmt) == noErr,
              let fmt else { return nil }
        format = fmt
        // 彩色要 BGRA；透明度只要 Y 平面（原始 0–255 值就是 alpha）
        let pixel = alphaPlane ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange : kCVPixelFormatType_32BGRA
        let attrs: [CFString: Any] = [kCVPixelBufferPixelFormatTypeKey: pixel]
        var s: VTDecompressionSession?
        guard VTDecompressionSessionCreate(allocator: nil, formatDescription: fmt, decoderSpecification: nil,
                                           imageBufferAttributes: attrs as CFDictionary,
                                           outputCallback: nil, decompressionSessionOut: &s) == noErr,
              let s else { return nil }
        session = s
    }

    deinit {
        if let session { VTDecompressionSessionInvalidate(session) }
    }

    /// 同步解一個影格
    func decode(_ data: Data) -> CVPixelBuffer? {
        guard let session else { return nil }
        var block: CMBlockBuffer?
        let len = data.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: len,
                                                 blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
                                                 dataLength: len, flags: 0, blockBufferOut: &block) == noErr,
              let block else { return nil }
        let copied = data.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: len) }
        guard copied == noErr else { return nil }
        var sample: CMSampleBuffer?
        var size = len
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format,
                                        sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr,
              let sample else { return nil }
        var out: CVPixelBuffer?
        let st = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
            if status == noErr, let image { out = image }
        }
        guard st == noErr else { return nil }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        return out
    }
}

// MARK: - 逐格產生帶透明的 CGImage

final class WebMFrameSource {
    let video: WebMVideo
    private var color: VP9Decoder?
    private var alpha: VP9Decoder?
    private var index = 0

    init?(data: Data) {
        guard let v = WebMVideo.parse(data) else { return nil }
        video = v
        guard reset() else { return nil }
    }

    /// 回到第一格（VP9 的後續影格依賴前面的影格，循環時要重建解碼器）
    @discardableResult
    func reset() -> Bool {
        index = 0
        color = VP9Decoder(width: video.width, height: video.height, alphaPlane: false)
        alpha = video.frames.contains { $0.alpha != nil }
            ? VP9Decoder(width: video.width, height: video.height, alphaPlane: true) : nil
        return color != nil
    }

    /// 下一格與它該顯示多久；播到底自動從頭
    func next() -> (CGImage, Double)? {
        if index >= video.frames.count { reset() }
        let f = video.frames[index]
        let nextTime = index + 1 < video.frames.count ? video.frames[index + 1].time : video.duration
        index += 1
        guard let c = color?.decode(f.data) else { return nil }
        let a = f.alpha.flatMap { alpha?.decode($0) }
        guard let img = Self.compose(color: c, alpha: a) else { return nil }
        return (img, max(nextTime - f.time, 1.0 / 60))
    }

    /// BGRA＋Y 平面 → 預乘透明的 CGImage
    static func compose(color: CVPixelBuffer, alpha: CVPixelBuffer?) -> CGImage? {
        CVPixelBufferLockBaseAddress(color, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(color, .readOnly) }
        let w = CVPixelBufferGetWidth(color), h = CVPixelBufferGetHeight(color)
        guard let src = CVPixelBufferGetBaseAddress(color) else { return nil }
        let srcRow = CVPixelBufferGetBytesPerRow(color)
        let dstRow = w * 4
        var out = [UInt8](repeating: 0, count: dstRow * h)

        var aBase: UnsafeMutableRawPointer?
        var aRow = 0
        if let alpha {
            CVPixelBufferLockBaseAddress(alpha, .readOnly)
            aBase = CVPixelBufferGetBaseAddressOfPlane(alpha, 0)
            aRow = CVPixelBufferGetBytesPerRowOfPlane(alpha, 0)
        }
        defer { if let alpha { CVPixelBufferUnlockBaseAddress(alpha, .readOnly) } }

        out.withUnsafeMutableBytes { dst in
            let d = dst.bindMemory(to: UInt8.self).baseAddress!
            let s = src.assumingMemoryBound(to: UInt8.self)
            let ap = aBase?.assumingMemoryBound(to: UInt8.self)
            for y in 0..<h {
                let sr = s + y * srcRow, dr = d + y * dstRow
                let ar = ap.map { $0 + y * aRow }
                for x in 0..<w {
                    let av = ar.map { UInt16($0[x]) } ?? 255
                    let o = x * 4
                    dr[o] = UInt8(UInt16(sr[o]) * av / 255)
                    dr[o + 1] = UInt8(UInt16(sr[o + 1]) * av / 255)
                    dr[o + 2] = UInt8(UInt16(sr[o + 2]) * av / 255)
                    dr[o + 3] = UInt8(av)
                }
            }
        }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let provider = CGDataProvider(data: Data(out) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: dstRow,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
