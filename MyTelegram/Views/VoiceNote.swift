import AVFoundation
import SwiftUI
import TDLibKit

/// A12 語音訊息播放器（全 App 同時只播一則）。
/// Telegram 的語音是 OGG/Opus：AVAudioPlayer 播不了，AVAudioFile＋AVAudioEngine 可以。
/// 中間接 AVAudioUnitTimePitch 做 1×／1.5×／2× 變速（音調不變）。
@MainActor
final class VoicePlayer: ObservableObject {
    static let shared = VoicePlayer()

    struct Key: Hashable { let chatId: Int64; let messageId: Int64 }

    @Published private(set) var current: Key?
    @Published private(set) var isPlaying = false
    @Published private(set) var position: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var rate: Float = {
        let r = UserDefaults.standard.float(forKey: "voice.rate")
        return r > 0 ? r : 1
    }() {
        didSet {
            timePitch.rate = rate
            UserDefaults.standard.set(rate, forKey: "voice.rate")
        }
    }

    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private var file: AVAudioFile?
    private var startFrame: AVAudioFramePosition = 0
    private var timer: Timer?
    /// 每次重新排程就 +1；舊排程的「播完」回呼一律忽略（停止、跳轉也會觸發回呼）
    private var generation = 0

    private init() {
        engine.attach(node)
        engine.attach(timePitch)
    }

    func play(_ key: Key, path: String, from fraction: Double = 0) {
        stop()
        guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: path)) else { return }
        file = f
        current = key
        duration = Double(f.length) / f.processingFormat.sampleRate
        engine.connect(node, to: timePitch, format: f.processingFormat)
        engine.connect(timePitch, to: engine.mainMixerNode, format: f.processingFormat)
        timePitch.rate = rate
        do { try engine.start() } catch { stop(); return }
        schedule(from: fraction)
        node.play()
        isPlaying = true
        startTimer()
    }

    func toggle() {
        guard file != nil else { return }
        if isPlaying {
            node.pause()
            isPlaying = false
            timer?.invalidate()
            updatePosition()
        } else {
            if !engine.isRunning { try? engine.start() }
            node.play()
            isPlaying = true
            startTimer()
        }
    }

    /// 跳到某個比例位置（0–1）；暫停中跳轉後維持暫停
    func seek(to fraction: Double) {
        guard file != nil else { return }
        generation += 1
        node.stop()
        schedule(from: fraction)
        if isPlaying { node.play() } else { position = min(max(fraction, 0), 1) * duration }
    }

    func stop() {
        generation += 1
        timer?.invalidate()
        node.stop()
        engine.stop()
        file = nil
        current = nil
        isPlaying = false
        position = 0
    }

    func cycleRate() {
        rate = rate < 1.25 ? 1.5 : (rate < 1.75 ? 2 : 1)
    }

    private func schedule(from fraction: Double) {
        guard let f = file else { return }
        generation += 1
        let gen = generation
        startFrame = AVAudioFramePosition(min(max(fraction, 0), 0.999) * Double(f.length))
        let count = AVAudioFrameCount(max(f.length - startFrame, 1))
        position = Double(startFrame) / f.processingFormat.sampleRate
        node.scheduleSegment(f, startingFrame: startFrame, frameCount: count, at: nil,
                             completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                guard let self, gen == self.generation else { return }
                self.stop() // 播完回到未播放狀態
            }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updatePosition() }
        }
    }

    private func updatePosition() {
        guard let f = file, let t = node.lastRenderTime, let pt = node.playerTime(forNodeTime: t) else { return }
        let p = Double(startFrame) / f.processingFormat.sampleRate + Double(pt.sampleTime) / pt.sampleRate
        position = min(max(p, 0), duration)
    }
}

extension TelegramService {
    /// 告訴 Telegram 語音已播放（對方會看到「已聽」，藍點消失）
    func markContentOpened(chatId: Int64, messageId: Int64) async {
        _ = try? await client.openMessageContent(chatId: chatId, messageId: messageId)
    }
}

/// 泡泡裡的語音訊息：播放鍵＋波形（可點擊跳轉）＋時間＋未聽藍點＋變速
struct VoiceNoteView: View {
    @EnvironmentObject private var telegram: TelegramService
    @ObservedObject private var player = VoicePlayer.shared
    let message: Message
    let note: VoiceNote
    let isListened: Bool
    let outgoing: Bool
    @State private var wantsPlay = false

    private var key: VoicePlayer.Key { .init(chatId: message.chatId, messageId: message.id) }
    private var path: String? { telegram.localPath(for: note.voice) }
    private var isCurrent: Bool { player.current == key }
    private var progress: Double {
        guard isCurrent, player.duration > 0 else { return 0 }
        return player.position / player.duration
    }
    private var samples: [Double] { Self.decodeWaveform(note.waveform) }
    /// 波形長度隨語音長度變化（跟官方 App 一樣，短語音短、長語音長）
    private var waveWidth: CGFloat { min(max(90 + CGFloat(note.duration) * 3, 110), 210) }

    private var fg: Color { outgoing ? .white : .accentColor }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: tap) {
                ZStack {
                    Circle().fill(fg)
                    if wantsPlay && path == nil {
                        ProgressView().controlSize(.small).tint(outgoing ? .accentColor : .white)
                    } else {
                        Image(systemName: isCurrent && player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(outgoing ? AccentTheme.current.color : .white)
                            .offset(x: isCurrent && player.isPlaying ? 0 : 1.5)
                    }
                }
                .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
            .help(isCurrent && player.isPlaying ? L("暫停") : L("播放"))

            VStack(alignment: .leading, spacing: 4) {
                WaveformBars(samples: samples, progress: progress, color: fg,
                             dim: outgoing ? .white.opacity(0.4) : .secondary.opacity(0.45))
                    .frame(width: waveWidth, height: 22)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                        seek(to: Double(v.location.x / waveWidth))
                    })
                HStack(spacing: 6) {
                    Text(timeLabel).font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(outgoing ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                    if !isListened && !outgoing {
                        Circle().fill(AccentTheme.current.color).frame(width: 6, height: 6)
                    }
                    if isCurrent {
                        Button { player.cycleRate() } label: {
                            Text(rateLabel).font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Capsule().fill(fg.opacity(0.18)))
                                .foregroundStyle(fg)
                        }
                        .buttonStyle(.plain)
                        .help(L("播放速度"))
                    }
                }
            }
        }
        .padding(.vertical, 2)
        .onChange(of: path) { _, new in
            if wantsPlay, let new { wantsPlay = false; start(new, from: 0) }
        }
    }

    private var timeLabel: String {
        if isCurrent { return "\(Self.fmt(player.position)) / \(Self.fmt(Double(note.duration)))" }
        return Self.fmt(Double(note.duration))
    }

    private var rateLabel: String {
        player.rate == 1 ? "1×" : (player.rate == 2 ? "2×" : "1.5×")
    }

    private func tap() {
        if isCurrent { player.toggle(); return }
        if let path { start(path, from: 0) } else {
            wantsPlay = true
            telegram.download(note.voice, priority: 32)
        }
    }

    private func seek(to fraction: Double) {
        if isCurrent { player.seek(to: fraction) } else if let path { start(path, from: fraction) }
    }

    private func start(_ path: String, from fraction: Double) {
        player.play(key, path: path, from: fraction)
        if !isListened && !outgoing {
            Task { await telegram.markContentOpened(chatId: message.chatId, messageId: message.id) }
        }
    }

    static func fmt(_ s: Double) -> String {
        let t = Int(s.rounded(.down))
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    /// TDLib 的波形：每個取樣 5 bit、低位在前緊密排列，值 0–31
    static func decodeWaveform(_ data: Data) -> [Double] {
        let bytes = [UInt8](data)
        let count = bytes.count * 8 / 5
        guard count > 0 else { return [] }
        return (0..<count).map { i in
            let bit = i * 5
            let lo = UInt16(bytes[bit / 8])
            let hi = bit / 8 + 1 < bytes.count ? UInt16(bytes[bit / 8 + 1]) : 0
            return Double(((lo | hi << 8) >> UInt16(bit % 8)) & 31) / 31
        }
    }
}

/// 波形長條：已播放部分用主色，其餘用淡色
private struct WaveformBars: View {
    let samples: [Double]
    let progress: Double
    let color: Color
    let dim: Color

    var body: some View {
        Canvas { ctx, size in
            let barW: CGFloat = 2, gap: CGFloat = 1.5
            let n = max(Int((size.width + gap) / (barW + gap)), 1)
            for i in 0..<n {
                // 把原始取樣重新取樣到 n 條（沒有波形資料就畫一條低平線）
                let v: Double
                if samples.isEmpty { v = 0.15 } else {
                    let a = i * samples.count / n, b = max((i + 1) * samples.count / n, a + 1)
                    v = samples[a..<min(b, samples.count)].max() ?? 0
                }
                let h = max(2, CGFloat(v) * size.height)
                let x = CGFloat(i) * (barW + gap)
                let rect = CGRect(x: x, y: (size.height - h) / 2, width: barW, height: h)
                let played = (x + barW / 2) / size.width <= progress
                ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(played ? color : dim))
            }
        }
    }
}
