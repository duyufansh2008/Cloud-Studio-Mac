import CoreAudio
import Foundation

// The 1.1 card carries an unscaled mix. Its volume controls are a remote
// for the physical headphone output. Never bind BlackHole or another route.
@MainActor final class VolumeRelay {
  static let model = "local.cloudstudio.Surround71_LinkedVolume_v1"
  static func isLinked(_ id: AudioObjectID) -> Bool {
    var p = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyModelUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
    var ref: Unmanaged<CFString>?
    var n = UInt32(MemoryLayout.size(ofValue: ref))
    guard AudioObjectGetPropertyData(id, &p, 0, nil, &n, &ref) == 0, let ref else { return false }
    return (ref.takeRetainedValue() as String) == model
  }
  private let device: Port
  private let remote: Port
  private var observations:
    [(UInt32, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
  private var expected = 0.0, physical = [Double]()
  private var expectedMute = false, hardwareMute = false
  private var settle = 0.0
  private var active = false
  private var syncPending = false
  private let clock = ProcessInfo.processInfo
  var changed: (() -> Void)?
  var failed: (() -> Void)?
  private let tolerance = 0.00055
  init(card: UInt32, headset: UInt32) {
    device = Port(id: headset, input: false)
    remote = Port(id: card, input: false)
  }
  func attach() -> Bool {
    guard !active, Self.isLinked(remote.id), remote.channels == [0],
      let hardware = device.levels.max(), let mute = device.mute,
      remote.mute != nil, hardware.isFinite
    else { return false }
    physical = device.levels
    expected = hardware
    hardwareMute = mute
    expectedMute = mute
    // Transfer only headset -> card at startup, never the card's saved volume.
    guard remote.set([hardware]), remote.mute(mute) else { return false }
    settle = clock.systemUptime + 1.2
    active = true
    for port in [device, remote] {
      var list = port.channels.map { port.property(kAudioDevicePropertyVolumeScalar, $0) }
      list.append(port.property(kAudioDevicePropertyMute))
      for var address in list {
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
          Task { @MainActor in self?.schedule() }
        }
        if AudioObjectAddPropertyListenerBlock(port.id, &address, .main, block) == noErr {
          observations.append((port.id, address, block))
        } else {
          detach()
          return false
        }
      }
    }
    return true
  }
  private func schedule() {
    guard active && !syncPending else { return }
    syncPending = true
    Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(8))
      guard let self else { return }
      self.syncPending = false
      self.reconcile()
    }
  }
  func detach() {
    active = false
    for (id, addr, block) in observations {
      var addr = addr
      AudioObjectRemovePropertyListenerBlock(id, &addr, .main, block)
    }
    observations.removeAll()
    changed = nil
    failed = nil
  }
  func reconcile() {
    guard active else { return }
    let levels = device.levels
    guard levels.count == physical.count, let actual = levels.max(), let dial = remote.levels.first,
      let muted = device.mute, let silent = remote.mute, actual.isFinite, dial.isFinite,
      (0...1).contains(dial)
    else {
      failed?()
      return
    }
    let localChange = zip(levels, physical).contains { abs($0 - $1) > tolerance }
    let remoteChange = abs(dial - expected) > tolerance
    let localMute = hardwareMute != muted
    let remoteMute = expectedMute != silent
    if !localChange && !remoteChange && !localMute && !remoteMute { return }
    var modified = false
    let startup = clock.systemUptime < settle
    // Hardware wins races with restored OS settings and device reconnects.
    if localChange || (startup && remoteChange && dial > actual) {
      physical = levels
      expected = actual
      if abs(dial - actual) > tolerance && !remote.set([actual]) {
        failed?()
        return
      }
      modified = true
    } else if remoteChange {
      let goal = levels.map { actual > 0 ? min(1, max(0, $0 * dial / actual)) : dial }
      guard device.set(goal) else {
        failed?()
        return
      }
      physical = goal
      expected = dial
      modified = true
    }
    if localMute || (startup && remoteMute && !silent) {
      hardwareMute = muted
      expectedMute = muted
      if silent != muted && !remote.mute(muted) {
        failed?()
        return
      }
      modified = true
    } else if remoteMute {
      guard device.mute(silent) else {
        failed?()
        return
      }
      expectedMute = silent
      hardwareMute = silent
      modified = true
    }
    if modified { changed?() }
  }
}
