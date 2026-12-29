import Foundation

// Counting requires a stable low -> raised -> low sequence. Missing frames or
// pause discard the half cycle; a still pose and confidence jitter cannot count.
final class PoseCycleCounter {
  private(set) var cycles = 0
  private var ready = false, raised = false
  private var candidate: String?, since = 0.0, last = -1.0
  func update(phase: String?, timestamp: Double) {
    if last >= 0 && (timestamp <= last || timestamp - last > 0.6) { resetTracking() }
    last = timestamp
    guard let phase else { resetTracking(); return }
    if candidate != phase { candidate = phase; since = timestamp; return }
    guard timestamp - since >= 0.35 else { return }
    if phase == "low" {
      if ready && raised { cycles += 1; raised = false }
      ready = true
    } else if phase == "raised", ready { raised = true }
  }
  func resetTracking() { ready = false; raised = false; candidate = nil; last = -1 }
}
