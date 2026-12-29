import AVFoundation
import XCTest
@testable import TaijiVoice

final class VoiceActivityDetectorTests: XCTestCase {
    func testLoudToneDoesNotBecomeSpeech() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let detector = try VoiceActivityDetector(inputFormat: format)
        let tone = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32000))
        tone.frameLength = 32000
        for i in 0..<32000 { tone.floatChannelData![0][i] = 0.8 * sin(Float(i) * 2 * .pi * 440 / 16000) }
        try feed(tone, sizes: [997], detector: detector)
        XCTAssertFalse(detector.hasSpeech)
        XCTAssertFalse(try finishWithSilence(format: format, detector: detector))
    }

    func testShortUtteranceEndsAfterPause() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let detector = try VoiceActivityDetector(inputFormat: format)
        let speech = try convertedSpeech(format: format)
        speech.frameLength = min(speech.frameLength, 16000)
        try feed(speech, sizes: [101, 997], detector: detector)
        XCTAssertTrue(detector.hasSpeech)
        XCTAssertTrue(try finishWithSilence(format: format, detector: detector))
    }

    func testSilenceDoesNotBecomeATurn() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let detector = try VoiceActivityDetector(inputFormat: format)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        buffer.frameLength = 1024
        buffer.floatChannelData![0].initialize(repeating: 0, count: 1024)
        for _ in 0..<100 {
            XCTAssertFalse(try detector.process(buffer))
        }
        XCTAssertFalse(detector.hasSpeech)
    }

    func testSpeechFollowedByPauseEndsTurnAtDifferentHardwareRates() throws {
        for rate in [16000.0, 44100, 48000] {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
            let detector = try VoiceActivityDetector(inputFormat: format)
            let speech = try convertedSpeech(format: format)
            // Deliberately avoid a multiple of 576 so partial model frames cross callbacks.
            try feed(speech, sizes: [101, 997, 257, 1024], detector: detector)
            XCTAssertTrue(detector.hasSpeech, "Speech lost at \(rate) Hz")
            XCTAssertTrue(try finishWithSilence(format: format, detector: detector))
        }
    }

    func testStereoAndASecondRecordingHaveIndependentState() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
        let first = try VoiceActivityDetector(inputFormat: format)
        try feed(convertedSpeech(format: format), sizes: [1024], detector: first)
        XCTAssertTrue(first.hasSpeech)
        XCTAssertTrue(try finishWithSilence(format: format, detector: first))
        let next = try VoiceActivityDetector(inputFormat: format)
        XCTAssertFalse(try finishWithSilence(format: format, detector: next))
        XCTAssertFalse(next.hasSpeech)
    }

    private func convertedSpeech(format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "speech", withExtension: "aiff", subdirectory: "Fixtures"))
        let file = try AVAudioFile(forReading: url)
        let input = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: input)
        let converter = try XCTUnwrap(AVAudioConverter(from: file.processingFormat, to: format))
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * format.sampleRate / input.format.sampleRate)) + 1024
        let output = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity))
        var supplied = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if supplied { status.pointee = .endOfStream; return nil }
            supplied = true; status.pointee = .haveData; return input
        }
        if let error { throw error }
        return output
    }

    private func feed(_ input: AVAudioPCMBuffer, sizes: [Int], detector: VoiceActivityDetector) throws {
        var offset = 0, index = 0
        while offset < Int(input.frameLength) {
            let count = min(sizes[index % sizes.count], Int(input.frameLength) - offset)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: input.format, frameCapacity: AVAudioFrameCount(count)))
            buffer.frameLength = AVAudioFrameCount(count)
            for channel in 0..<Int(input.format.channelCount) {
                buffer.floatChannelData![channel].update(from: input.floatChannelData![channel] + offset, count: count)
            }
            _ = try detector.process(buffer)
            offset += count; index += 1
        }
    }

    private func finishWithSilence(format: AVAudioFormat, detector: VoiceActivityDetector) throws -> Bool {
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024))
        buffer.frameLength = 1024
        for channel in 0..<Int(format.channelCount) {
            buffer.floatChannelData![channel].initialize(repeating: 0, count: 1024)
        }
        for _ in 0..<100 {
            if try detector.process(buffer) { return true }
        }
        return false
    }
}
