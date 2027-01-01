import CoreAudio
import Foundation
import HX
import SystemAudioTap

let modelName = "HyperX Cloud III S Wireless"
struct Port: Equatable {
  let id: UInt32
  var input: Bool
  var scope: UInt32 { input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput }
  func property(_ key: UInt32, _ channel: UInt32 = 0) -> AudioObjectPropertyAddress {
    .init(mSelector: key, mScope: scope, mElement: channel)
  }
  func read<T>(_ addr: AudioObjectPropertyAddress, _ initial: T) -> T? {
    var p = addr
    var v = initial
    var size = UInt32(MemoryLayout<T>.size)
    let err = withUnsafeMutableBytes(of: &v) {
      AudioObjectGetPropertyData(id, &p, 0, nil, &size, $0.baseAddress!)
    }
    return err == 0 ? v : nil
  }
  func write<T>(_ addr: AudioObjectPropertyAddress, _ value: T) -> Bool {
    var p = addr
    var v = value
    return withUnsafeBytes(of: &v) {
      AudioObjectSetPropertyData(id, &p, 0, nil, UInt32($0.count), $0.baseAddress!) == 0
    }
  }
  var channels: [UInt32] {
    var p = property(kAudioDevicePropertyVolumeScalar)
    if AudioObjectHasProperty(id, &p) { return [0] }
    return [1, 2].filter {
      var q = property(kAudioDevicePropertyVolumeScalar, $0)
      return AudioObjectHasProperty(id, &q)
    }
  }
  var levels: [Double] {
    channels.compactMap {
      read(property(kAudioDevicePropertyVolumeScalar, $0), Float(0)).map { Double($0) }
    }
  }
  var mute: Bool? { read(property(kAudioDevicePropertyMute), UInt32(0)).map { $0 != 0 } }
  func mute(_ yes: Bool) -> Bool { write(property(kAudioDevicePropertyMute), UInt32(yes ? 1 : 0)) }
  func set(_ values: [Double]) -> Bool {
    let ch = channels
    let old = levels
    guard !ch.isEmpty, old.count == ch.count, values.count == ch.count else { return false }
    for i in ch.indices {
      if !write(property(kAudioDevicePropertyVolumeScalar, ch[i]), Float(min(1, max(0, values[i]))))
      {
        for j in 0..<i {
          _ = write(property(kAudioDevicePropertyVolumeScalar, ch[j]), Float(old[j]))
        }
        return false
      }
    }
    return true
  }
  func choose() -> Bool {
    let key =
      input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice
    return Port(id: AudioObjectID(kAudioObjectSystemObject), input: input).write(
      .init(mSelector: key, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0), id)
  }
}
struct Stage: Codable, Equatable {
  var enabled = false
  var angle = 35.0
  var blend = 0.27
  var room = 0.09
  var distance = 1.8
  var left = 0.0
  var right = 0.0
  // Optional fields permit decoding curves from version 1.1.
  var useNative: Bool? = true
  var azimuth: Double?
  var elevation: Double?
  var strength: Double?
  var matrix: Int?
  var layout: Int { matrix ?? 2 }
  var native: Bool { useNative ?? false }
  var valid: Bool {
    [2, 8, 12].contains(layout) && (-180...180).contains(azimuth ?? 0)
      && (-60...60).contains(elevation ?? 0)
      && (0...1).contains(strength ?? 1) && (10...75).contains(angle) && (0...0.6).contains(blend)
      && (0...0.35).contains(room)
      && (0.5...5).contains(distance) && (-24...0).contains(left) && (-24...0).contains(right)
  }
}
struct Curve: Codable, Equatable {
  static let centers: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
  var hz = centers
  var gains = Array(repeating: 0.0, count: 10)
  var q = Array(repeating: 1.0, count: 10)
  var kinds = Array(repeating: Int32(0), count: 10)
  var trim = 0.0
  var width = 1.0
  var stage = Stage()
  var isSimple: Bool {
    hz == Self.centers && q.allSatisfy { $0 == 1 } && kinds.allSatisfy { $0 == 0 }
  }
  var valid: Bool {
    stage.valid && [hz.count, gains.count, q.count, kinds.count].allSatisfy { $0 == 10 }
      && hz.allSatisfy { (20...20000).contains($0) } && gains.allSatisfy { (-8...8).contains($0) }
      && q.allSatisfy { (0.2...8).contains($0) } && kinds.allSatisfy { (0...2).contains($0) }
      && (-36...0).contains(trim) && (0...1.6).contains(width)
  }
  static let factory: [(String, [Double])] = [
    ("平直", Array(repeating: 0, count: 10)),
    ("低音增强", [3.5, 2.5, 1, 0, 0, 0, 0, 0, 0, 0]),
    ("低音减弱", [-3.5, -2.5, -1, 0, 0, 0, 0, 0, 0, 0]),
    ("高音增强", [0, 0, 0, 0, 0, 0, 0, 2, 2, 1]),
    ("高音减弱", [0, 0, 0, 0, 0, 0, 0, -2, -2, -1]),
    ("均衡", [2, 1, 0, 0.5, 1.5, 0.5, 0, 0, 0, 0]),
    ("游戏", [2.5, 1.5, 0, 0, 0, 1, 2, 2, 1, 0]),
    ("语音聊天", [0, 0, 0, 0, 0, 0, 1.5, 2.5, 1, 0]),
    ("Janice", [3.2, 1.9, 0.7, 0.5, 0.9, 3.7, 5.5, 3, 0, 0]),
    ("Vincent · 彩虹六号", [0, -3, -3, 0, 0, 0, 0, 0, 0, 0]),
  ]
  static func voice(_ preset: Int) -> Curve {
    var c = Curve()
    if preset == 1 || preset == 3 {
      c.hz[0] = 300
      c.hz[1] = 1500
      c.q[0] = 0.5
      c.q[1] = 0.5
      c.gains[0] = 5
      c.gains[1] = preset == 1 ? 5 : -5
      c.kinds[0] = 1
      c.kinds[1] = 2
    } else if preset == 2 {
      for (i, f) in [140.0, 500, 1800].enumerated() {
        c.hz[i] = f
        c.q[i] = 0.5
        c.gains[i] = 4
      }
    }
    return c
  }
}
final class Processor: RealtimeAudioProcessor {
  let dsp = engineNew()!
  var curve = Curve()
  var flags: Int32 = 0
  var change = VoiceChange()
  var character: LocalCharacter?
  private(set) var voiceDelay = 0.0
  private(set) var binaural: OpaquePointer?
  private let supportsStage: Bool
  init(spatial: Bool = false) { supportsStage = spatial }
  deinit {
    stageFree(binaural)
    engineFree(dsp)
  }
  var algorithm: String {
    switch stageAlgorithm(binaural) {
    case 6: return "Apple HRTF HQ"
    case 2: return "Apple HRTF"
    default: return "轻量模式"
    }
  }
  func releaseStage() {
    stageFree(binaural)
    binaural = nil
  }
  func prepare(sampleRate: Double, channelCount: Int, maximumFrameCount: Int) {
    releaseStage()
    if supportsStage { binaural = stageChannels(sampleRate, 12) ?? stageCreate(sampleRate) }
    engineInit(dsp, sampleRate)
    if flags & 1024 != 0 {
      engineCharacter(dsp, sampleRate == 48000 ? character?.ptr : nil)
      voiceDelay = sampleRate == 48000 && character != nil ? 38 : 0
    } else if flags & 8 != 0 {
      voiceDelay = Double(engineVoicePrepare(dsp, change.detail ? 1 : 0)) * 1000 / sampleRate
    }
    commit()
  }
  func commit() {
    let c = curve
    guard c.valid else { return }
    let t = c.stage
    let apple = t.enabled && t.native && binaural != nil
    if t.layout == 2 {
      stageLayout(binaural, 2, 0, 0, 0, 0, 0, 0)
      stageSet(
        binaural, apple ? 1 : 0, t.angle, t.distance, t.azimuth ?? 0, t.elevation ?? 0, t.room,
        t.strength ?? 1, t.left, t.right)
    } else {
      stageLayout(binaural, Int32(t.layout), t.azimuth ?? 0, t.distance, t.room, 0, 0, -6)
      stageWet(binaural, apple ? t.strength ?? 1 : 0)
    }
    let space = [t.angle, t.blend, t.room, t.distance, pow(10, t.left / 20), pow(10, t.right / 20)]
    engineVoiceSettings(
      dsp, change.neural != nil ? (change.tune ?? 0) : change.shift, change.formant, change.robot)
    engineSet(
      dsp, c.hz, c.gains, c.q, c.kinds, c.trim, c.width, flags | (t.enabled && !apple ? 16 : 0),
      space)
  }
  func process(_ p: UnsafeMutablePointer<Float>, frameCount: Int, channelCount: Int) {
    if channelCount == 2 {
      engineRun(dsp, p, Int32(frameCount))
      stageProcess(binaural, p, Int32(frameCount))
    }
  }
}
