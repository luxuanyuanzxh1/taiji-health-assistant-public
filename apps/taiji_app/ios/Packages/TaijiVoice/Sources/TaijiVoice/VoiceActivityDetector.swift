import AVFoundation
import SileroVAD

/// One recording, called serially with the engine's hardware-format buffers.
public final class VoiceActivityDetector {
    private let converter: AVAudioConverter
    private let format: AVAudioFormat
    private let vad: SileroVAD
    private var pending = [Float]()
    private var boundary = SpeechBoundary()
    public var hasSpeech: Bool { boundary.hasSpeech }

    public init(inputFormat: AVAudioFormat) throws {
        guard let mono = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1),
              let converter = AVAudioConverter(from: inputFormat, to: mono) else {
            throw VoiceActivityError.conversion
        }
        self.converter = converter
        format = mono
        vad = try SileroVAD()
        vad.reset()
    }

    /// Returns true only after detected speech is followed by about a second of silence.
    public func process(_ input: AVAudioPCMBuffer) throws -> Bool {
        if boundary.isComplete { return true }
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * format.sampleRate / input.format.sampleRate)) + 576
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw VoiceActivityError.conversion
        }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true; status.pointee = .haveData; return input
        }
        if let error { throw error }
        guard status != .error else { throw VoiceActivityError.conversion }
        if let samples = output.floatChannelData?[0] {
            pending.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
        }
        var offset = 0
        while pending.count - offset >= SileroVAD.chunkSize {
            let probability = try vad.process(Array(pending[offset..<(offset + SileroVAD.chunkSize)]))
            boundary.observe(probability)
            offset += SileroVAD.chunkSize
            if boundary.isComplete { break }
        }
        // Keep the partial frame across tap callbacks; hardware buffers are rarely 576 samples.
        if offset > 0 { pending.removeFirst(offset) }
        return boundary.isComplete
    }
}

struct SpeechBoundary {
    private var speechFrames = 0, silentFrames = 0
    private(set) var hasSpeech = false, isComplete = false
    mutating func observe(_ probability: Float) {
        if probability >= 0.5 {
            speechFrames += 1
            silentFrames = 0
            if speechFrames >= 3 { hasSpeech = true }
        } else {
            speechFrames = 0
            if hasSpeech { silentFrames += 1 }
            if silentFrames >= 28 { isComplete = true }
        }
    }
}

enum VoiceActivityError: Error { case conversion }
