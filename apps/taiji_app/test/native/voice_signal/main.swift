import Foundation

var missing = VoiceInputSignal()
precondition(!missing.isUnavailable(after: 2.9))
precondition(missing.isUnavailable(after: 3))

var zeros = VoiceInputSignal()
let silence = [Float](repeating: 0, count: 1024)
let zeroPower = silence.withUnsafeBufferPointer { zeros.observe($0) }
precondition(zeroPower == -120)
precondition(zeros.isUnavailable(after: 3))

// Quiet room noise is a working input, even below the speech/animation thresholds.
var quiet = VoiceInputSignal()
let room = [Float](repeating: 0.0000001, count: 1024)
_ = room.withUnsafeBufferPointer { quiet.observe($0) }
precondition(!quiet.isUnavailable(after: 15))

var speech = VoiceInputSignal()
let samples: [Float] = [0.5, -0.5, 0.5, -0.5]
let power = samples.withUnsafeBufferPointer { speech.observe($0) }
precondition(abs(power - (-6.0206)) < 0.001)
_ = silence.withUnsafeBufferPointer { speech.observe($0) }
precondition(!speech.isUnavailable(after: 15))
print("PASS input missing/zero/quiet/speech detection and RMS")
