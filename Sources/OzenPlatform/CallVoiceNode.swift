import AVFoundation
import OzenKit

enum CallVoiceNode {
    static let sampleRate = 16_000.0

    @discardableResult
    static func join(_ engine: AVAudioEngine, _ queue: CallVoiceQueue, cancellingEcho: Bool) -> Bool {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else { return false }
        if cancellingEcho {
            do { try engine.inputNode.setVoiceProcessingEnabled(true) } catch { return false }
            engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let voice = AVAudioSourceNode(format: format, renderBlock: block(for: queue))
        engine.attach(voice)
        engine.connect(voice, to: engine.mainMixerNode, format: format)
        return true
    }

    static func block(for queue: CallVoiceQueue) -> AVAudioSourceNodeRenderBlock {
        { @Sendable _, _, frames, buffers in
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                queue.take(into: UnsafeMutableBufferPointer(start: data, count: Int(frames)))
            }
            return noErr
        }
    }
}
