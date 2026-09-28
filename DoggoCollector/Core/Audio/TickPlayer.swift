//
//  TickPlayer.swift
//  DoggoCollector
//
//  The crown wheel's detent click (decision #47): a tiny, crisp "tik",
//  synthesised once (no bundled asset, same approach as WhistlePlayer) and
//  replayed on every card that clicks into the wheel's window — so a fast
//  flick reads as tik-tik-tik.
//
//  Latency is the whole point, so the engine is started ahead of time
//  (`prepare`) rather than on the first tick, and each tick interrupts the
//  last instead of queueing behind it. `.ambient` + mix-with-others: it
//  follows the silent switch and never ducks the user's music, like a
//  system picker's click.
//

import AVFoundation

final class TickPlayer {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let buffer: AVAudioPCMBuffer?

    init() {
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        buffer = Self.makeTick(format: format)
    }

    /// Spins the engine up so the first tick lands on time.
    func prepare() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning { try engine.start() }
            player.play()
        } catch {
            // A missing click never matters — the haptic still lands.
        }
    }

    func tick() {
        guard let buffer else { return }
        if !engine.isRunning { prepare() }
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying { player.play() }
    }

    func stop() {
        player.stop()
        engine.stop()
    }

    /// ~12ms: a bright 3.1kHz ping plus a touch of noise for the "tk"
    /// transient, both on a very fast exponential decay — a mechanical
    /// detent, not a beep.
    private static func makeTick(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let duration = 0.012
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let samples = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frameCount

        var generator = SeededGenerator(seed: 7)
        for frame in 0..<Int(frameCount) {
            let t = Double(frame) / sampleRate
            let envelope = exp(-t / 0.0016)
            let ping = sin(2 * .pi * 3100 * t)
            let noise = Double.random(in: -1...1, using: &generator)
            // A 0.2ms attack so the start itself doesn't pop.
            let attack = min(1, t / 0.0002)
            samples[frame] = Float((ping * 0.7 + noise * 0.3) * envelope * attack * 0.32)
        }
        return buffer
    }
}
