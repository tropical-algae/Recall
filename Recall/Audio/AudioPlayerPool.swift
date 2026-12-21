import AVFAudio

/// Each scheduled clip owns a voice until the mixer renders its last sample.
/// Queue serialization protects the free list, without serializing playback.
final class AudioPlayerPool {
    static let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    static let capacity = 16

    private let queue: DispatchQueue
    private let engine: AVAudioEngine
    private let players: [AVAudioPlayerNode]
    private var available: [AVAudioPlayerNode]
    private var generation = 0
    private var idleStop: DispatchWorkItem?
    private var routeChange: NSObjectProtocol?

    var gain: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }

    init(queue: DispatchQueue, engine: AVAudioEngine = AVAudioEngine()) throws {
        self.queue = queue
        self.engine = engine
        players = (0..<Self.capacity).map { _ in AVAudioPlayerNode() }
        available = players
        for player in players {
            engine.attach(player)
            #if compiler(>=6.4)
            if #available(macOS 27, *) {
                try engine.connectNode(player, to: engine.mainMixerNode, format: Self.format)
            } else {
                engine.connect(player, to: engine.mainMixerNode, format: Self.format)
            }
            #else
            engine.connect(player, to: engine.mainMixerNode, format: Self.format)
            #endif
        }
        routeChange = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            queue.async { [weak self] in self?.stop() }
        }
    }

    deinit {
        if let routeChange { NotificationCenter.default.removeObserver(routeChange) }
    }

    func play(_ clips: [AVAudioPCMBuffer]) throws {
        guard !clips.isEmpty, !available.isEmpty else { return }
        idleStop?.cancel()
        idleStop = nil
        if !engine.isRunning { try engine.start() }
        for clip in clips {
            // Under overload drop excess layers, never steal or queue a busy voice.
            guard let player = available.popLast() else { break }
            player.scheduleBuffer(clip, completionCallbackType: .dataRendered) { [weak self, weak player, queue, generation] _ in
                // Never stop the node from inside an AVAudioPlayerNode callback.
                queue.async { [weak self, weak player] in
                    guard let self, let player, generation == self.generation else { return }
                    self.release(player)
                }
            }
            #if compiler(>=6.4)
            if #available(macOS 27, *) {
                try player.playAudio()
            } else {
                player.play()
            }
            #else
            player.play()
            #endif
        }
    }

    private func release(_ player: AVAudioPlayerNode) {
        player.stop()
        available.append(player)
        guard available.count == players.count else { return }
        let work = DispatchWorkItem { [weak self] in self?.stop() }
        idleStop = work
        // A rendered buffer can still be in transit to a Bluetooth or AirPlay device.
        let grace = max(0.75, engine.outputNode.presentationLatency + 0.1)
        queue.asyncAfter(deadline: .now() + grace, execute: work)
    }

    func stop() {
        idleStop?.cancel()
        idleStop = nil
        generation &+= 1
        engine.stop()
        for player in players { player.stop() }
        available = players
    }
}
