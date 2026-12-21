import AVFAudio

enum SoundCue: Equatable {
    case open, close, input(Int), mistake, match, launched
}

protocol SoundPlaying: AnyObject {
    func setVolume(_ volume: Double)
    func play(_ cue: SoundCue)
    func suspend()
}

/// Input pitch follows the accepted prefix. The final key always uses the eighth sound.
struct SoundSelection {
    private var previous: [String: Int] = [:]

    mutating func clips(for cue: SoundCue) -> [String] {
        switch cue {
        case .open: return [variant("open", count: 3)]
        case .close: return [variant("close", count: 3)]
        case .input(let step): return ["input\(min(8, max(1, step)))"]
        case .mistake: return [variant("error", count: 3)]
        case .match: return ["input8", variant("complete", count: 4), "armed1", "armed2"]
        case .launched: return [variant("throw", count: 4)]
        }
    }

    private mutating func variant(_ name: String, count: Int) -> String {
        let last = previous[name]
        var next = Int.random(in: 1...(last == nil ? count : count - 1))
        if let last, next >= last { next += 1 }
        previous[name] = next
        return name + String(next)
    }
}

/// Only the control queue touches the graph, buffers or selection state. No disk
/// access or output device startup occurs on the hotkey or window event path.
final class SoundEffects: SoundPlaying {
    private let queue = DispatchQueue(label: "app.recall.sound", qos: .userInitiated)
    private var selection = SoundSelection()
    private var gain: Float = 0
    private var pool: AudioPlayerPool?
    private var buffers: [String: AVAudioPCMBuffer] = [:]

    func setVolume(_ volume: Double) {
        queue.async { [self] in
            let level = volume.isFinite ? min(1, max(0, volume)) : 0
            gain = Float(pow(level, 1.5))
            pool?.gain = gain
            if gain == 0 { reset() }
        }
    }

    func play(_ cue: SoundCue) {
        queue.async { [self] in
            guard gain > 0 else { return }
            let clips = selection.clips(for: cue).compactMap(buffer)
            guard !clips.isEmpty else { return }
            do {
                if pool == nil {
                    let mixer = try AudioPlayerPool(queue: queue)
                    mixer.gain = gain
                    pool = mixer
                }
                try pool?.play(clips)
            } catch {
                // A device may disappear during startup. Retry on the next event.
                reset()
            }
        }
    }

    func suspend() {
        queue.async { [self] in reset() }
    }

    private func reset() {
        pool?.stop()
        pool = nil
        buffers.removeAll()
    }

    private func buffer(named name: String) -> AVAudioPCMBuffer? {
        if let cached = buffers[name] { return cached }
        guard let url = Bundle.main.url(forResource: name, withExtension: "wav"),
              let decoded = Self.decode(url) else { return nil }
        buffers[name] = decoded
        return decoded
    }

    static func decode(_ url: URL) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url),
              file.processingFormat == AudioPlayerPool.format,
              (1...96_000).contains(file.length),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)) else { return nil }
        do {
            try file.read(into: buffer)
            return buffer.frameLength > 0 ? buffer : nil
        } catch {
            return nil
        }
    }
}
