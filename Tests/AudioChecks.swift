import AVFAudio

/// Renders actual AVAudioPlayerNode output in memory. Never opens the user's speakers.
@main
enum AudioChecks {
    static func main() throws {
        var selection = SoundSelection()
        for step in 1...8 {
            precondition(selection.clips(for: .input(step)) == ["input\(step)"])
        }
        let groups: [(SoundCue, String, Int)] = [
            (.open, "open", 3), (.close, "close", 3), (.mistake, "error", 3),
            (.match, "complete", 4), (.launched, "throw", 4)
        ]
        for (cue, prefix, count) in groups {
            var previous: String?
            for _ in 0..<100 {
                let clips = selection.clips(for: cue)
                let variable = cue == .match ? clips[1] : clips[0]
                precondition((1...count).contains { prefix + String($0) == variable })
                precondition(variable != previous)
                if cue == .match {
                    precondition(clips == ["input8", variable, "armed1", "armed2"])
                } else {
                    precondition(clips.count == 1)
                }
                previous = variable
            }
        }

        let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        var sounds: [String: AVAudioPCMBuffer] = [:]
        for (_, prefix, count) in groups + [(.input(1), "input", 8), (.match, "armed", 2)] {
            for i in 1...count {
                let key = prefix + String(i)
                let url = folder.appendingPathComponent(key + ".wav")
                guard let clip = SoundEffects.decode(url), clip.frameLength > 0 else {
                    fatalError("Missing or unreadable audio clip: \(url.lastPathComponent)")
                }
                sounds[key] = clip
            }
        }
        precondition(sounds.count == 27)
        try checkOverlap(sounds)
        try checkReuse(sounds["input1"]!)
        print("Audio: all 27 clips, variations, progress, overlap, mute, voice reuse and idle shutdown passed")
    }

    private static func checkReuse(_ clip: AVAudioPCMBuffer) throws {
        let queue = DispatchQueue(label: "app.recall.test.reuse")
        let engine = AVAudioEngine()
        let format = AudioPlayerPool.format
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
        let pool = try queue.sync { try AudioPlayerPool(queue: queue, engine: engine) }
        defer { queue.sync { pool.stop() } }
        let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
        // More clips than the pool can hold. A missing render callback will
        // exhaust the free list and turn the final bursts into silence.
        for _ in 0...AudioPlayerPool.capacity / 4 {
            try queue.sync {
                try pool.play(Array(repeating: clip, count: 4))
                var peak: Float = 0
                for _ in 0..<(clip.frameLength / 1024 + 3) {
                    let status = try engine.renderOffline(1024, to: block)
                    precondition(status == .success)
                    let samples = UnsafeBufferPointer(start: block.floatChannelData![0], count: 1024)
                    peak = max(peak, samples.map(abs).max() ?? 0)
                }
                precondition(peak > 0.01)
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        let deadline = Date().addingTimeInterval(3)
        while queue.sync(execute: { engine.isRunning }), Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        precondition(queue.sync { !engine.isRunning }, "Idle audio engine kept running")
    }

    private static func checkOverlap(_ sounds: [String: AVAudioPCMBuffer]) throws {
        let queue = DispatchQueue(label: "app.recall.test.audio")
        try queue.sync {
            let engine = AVAudioEngine()
            let format = AudioPlayerPool.format
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 1024)
            let pool = try AudioPlayerPool(queue: queue, engine: engine)
            defer { pool.stop() }
            let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
            func render() throws -> [Float] {
                let status = try engine.renderOffline(1024, to: block)
                precondition(status == .success && block.frameLength == 1024)
                return Array(UnsafeBufferPointer(start: block.floatChannelData![0], count: 1024))
            }
            let click = sounds["input1"]!
            let pcm = click.floatChannelData![0]
            pool.gain = 1
            try pool.play([click])
            let first = try render()
            precondition(first.contains { abs($0) > 0.01 })
            // Reuse even the same PCM buffer before its first voice has ended.
            try pool.play([click])
            let overlap = try render()
            for i in overlap.indices {
                precondition(abs(overlap[i] - (pcm[i] + pcm[i + 1024])) < 0.0001)
            }
            pool.gain = 0
            // Core Audio ramps the mixer gain across render blocks. The app
            // additionally stops the whole graph at zero to discard any tails.
            for _ in 0..<4 { _ = try render() }
            let silent = try render()
            precondition(silent.allSatisfy { abs($0) < 0.0001 })
            pool.stop()
            precondition(!engine.isRunning)
            pool.gain = 1
            try pool.play(["input8", "complete1", "armed1", "armed2"].compactMap { sounds[$0] })
            let match = try render()
            precondition(match.contains { abs($0) > 0.01 })
        }
    }
}
