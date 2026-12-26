//
//  SoundOutput.swift
//  Mini vMac
//

import AVFAudio

/// Plays the sound of the emulated Mac.
final class SoundOutput {
    private let engine = AVAudioEngine()
    private var source: AVAudioSourceNode?
    private var observer: (any NSObjectProtocol)?

    var isPlaying = false {
        didSet {
            if isPlaying != oldValue {
                isPlaying ? start() : stop()
            }
        }
    }

    private func start() {
        if source == nil, let format = AVAudioFormat(standardFormatWithSampleRate: EmulatorSampleRate, channels: 1) {
            let node = Self.makeSource(format: format)
            engine.attach(node)
            try? engine.connectNode(node, to: engine.mainMixerNode, format: format)
            source = node
            // The engine stops when the output device changes
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                                              queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if let self, self.isPlaying {
                        try? self.engine.start()
                    }
                }
            }
        }
        // Without an output device the emulated Mac is just silent
        try? engine.start()
    }

    private func stop() {
        engine.stop()
    }

    // The block runs on the audio thread
    private nonisolated static func makeSource(format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, buffers in
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                if let samples = buffer.mData?.assumingMemoryBound(to: Float.self) {
                    EmulatorReadSound(samples, frameCount)
                }
            }
            return noErr
        }
    }
}
