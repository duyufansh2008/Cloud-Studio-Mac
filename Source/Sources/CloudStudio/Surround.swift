import AVFoundation
import AppKit
import CoreAudio
import Foundation
import HX
import SystemAudioTap

final class GameRenderer: DiscreteInputRenderer {
  private(set) var stage: OpaquePointer?
  var algorithm: String { stageAlgorithm(stage) == 6 ? "Apple HRTF HQ" : "Apple HRTF" }
  func prepare() -> Bool {
    close()
    stage = stageChannels(48000, 8)
    guard stage != nil else { return false }
    stageLayout(stage, 8, 0, 1.4, 0.025, 0, 0, -6)
    return true
  }
  func close() {
    stageFree(stage)
    stage = nil
  }
  deinit { close() }
  func renderEight(
    _ source: UnsafePointer<Float>, into stereo: UnsafeMutablePointer<Float>, frames: Int
  ) {
    if busRender(stage, source, stereo, Int32(frames)) != 1 {
      stereo.update(repeating: 0, count: frames * 2)
    }
  }
}

enum GameLane {
  static let id = ["L", "R", "C", "LFE", "Ls", "Rs", "Lrs", "Rrs"]
  static let label = ["左前", "右前", "中置", "低频", "左侧", "右侧", "左后", "右后"]
  static let order = [0, 2, 1, 5, 7, 6, 4, 3]
  static let frequency = [660, 740, 830, 80, 520, 580, 410, 460]
}

// The channel test is a real 8ch playback client of the HAL driver. It
// cannot play to the default speakers if the requested device is missing.
@MainActor final class GameTest {
  private var engine: AVAudioEngine?
  private var node: AVAudioPlayerNode?
  private var stamp = UUID()
  var running: Bool { engine != nil }
  func stop() {
    stamp = UUID()
    node?.stop()
    engine?.stop()
    node = nil
    engine = nil
  }
  func play(
    _ id: UInt32, lanes: [Int], simultaneous: Bool = false, done: @escaping @MainActor () -> Void
  ) throws {
    stop()
    let check = stamp
    let engine = AVAudioEngine()
    let speaker = AVAudioPlayerNode()
    try engine.outputNode.auAudioUnit.setDeviceID(id)
    guard engine.outputNode.outputFormat(forBus: 0).channelCount == 8,
      let layout = AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_MPEG_7_1_C)
    else { throw SystemAudioError.audioFormatUnavailable }
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channelLayout: layout)
    let duration = 36000
    let count = simultaneous ? 86400 : lanes.count * duration + 4800
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
      let data = buffer.floatChannelData
    else { throw SystemAudioError.audioBufferAllocationFailed }
    buffer.frameLength = buffer.frameCapacity
    for i in 0..<8 { data[i].update(repeating: 0, count: count) }
    for (step, index) in lanes.enumerated() where (0..<8).contains(index) {
      let hz = Double(GameLane.frequency[index])
      let start = simultaneous ? 4800 : step * duration + 4800
      let length = simultaneous ? 72000 : 20640
      for n in 0..<length {
        let a = Double(n) * 2 * Double.pi * hz / 48000
        let envelope = min(1.0, Double(min(n, length - 1 - n)) / 1400)
        let v = index == 3 ? sin(a) : 0.73 * sin(a) + 0.18 * sin(a * 2.4) + 0.09 * sin(a * 4.35)
        let amplitude = 0.0008 * Double(index + 1)
        data[index][start + n] =
          simultaneous ? Float(sin(a) * envelope * amplitude) : Float(v * envelope * 0.018)
      }
    }
    engine.attach(speaker)
    engine.connect(speaker, to: engine.mainMixerNode, format: format)
    engine.connect(engine.mainMixerNode, to: engine.outputNode, format: format)
    engine.prepare()
    try engine.start()
    self.engine = engine
    node = speaker
    speaker.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
      Task { @MainActor in
        guard let self, self.stamp == check else { return }
        self.stop()
        done()
      }
    }
    speaker.play()
  }
}

@MainActor @Observable final class GameBus {
  static let uid = "local.cloudstudio.Surround71_UID"
  var card: AudioDevice?
  var running = false
  var requesting = false
  var testing = false { didSet { syncExpansion() } }
  var expandStereo = false {
    didSet {
      if persist { UserDefaults.standard.set(expandStereo, forKey: "expandMusic15") }
      syncExpansion()
    }
  }
  private func syncExpansion() {
    busStereo(renderer.stage, expandStereo && !testing ? 1 : 0)
  }
  var fieldLevels = Array(repeating: 0.0, count: 8)
  var inputKind: Int32 = 0
  var showField: Bool { inputKind == 2 && expandStereo && !testing }
  var title: String {
    if !running { return card == nil ? "等待安装" : "声卡已就绪" }
    if testing { return "正在依次试听各个方向" }
    switch inputKind {
    case 1: return "7.1 已开启  ·  当前收到左右两路"
    case 2: return "7.1 已开启  ·  正在为立体声加环绕"
    case 3: return "7.1 已开启  ·  检测到多声道声音"
    default: return "7.1 已开启  ·  等待播放"
    }
  }
  private(set) var linked = false
  @ObservationIgnored private var relay: VolumeRelay?
  var useDefault = false
  var manualRouting = false {
    didSet { if persist { UserDefaults.standard.set(manualRouting, forKey: "manualRouting18") } }
  }
  var routed = false
  var lowDelay = true {
    didSet { if persist { UserDefaults.standard.set(lowDelay, forKey: "gameLowDelay18") } }
  }
  var withEQ = true { didSet { applyEQ() } }
  var levels = Array(repeating: 0.0, count: 10)
  var lastInput = Array(repeating: 0.0, count: 10)
  var selected = 0
  var trims = [Double](repeating: 0, count: 8) { didSet { applyLevels() } }
  var muted = Set<Int>() { didSet { applyLevels() } }
  var solo: Int? { didSet { applyLevels() } }
  var latency = 0.0
  var dropouts: UInt64 = 0
  var count: UInt64 = 0
  var note = ""
  var outputID: UInt32?
  var sourceID: UInt32?
  var algorithm = ""
  var errorCount: Int32 { stageErrors(renderer.stage) }
  var virtualIsDefault = false
  var mix = Curve() { didSet { applyEQ() } }
  @ObservationIgnored let renderer = GameRenderer()
  @ObservationIgnored let post = Processor()
  @ObservationIgnored lazy var bridge = HALAudioForwarder(processor: post, discrete: renderer)
  @ObservationIgnored private let deviceManager = CoreAudioDeviceManager()
  @ObservationIgnored private let probe = GameTest()
  @ObservationIgnored private var fieldScratch = [Float](repeating: 0, count: 8)
  @ObservationIgnored private var headset: AudioDevice?
  @ObservationIgnored private var token = UUID()
  @ObservationIgnored private var lastCount: UInt64 = 0
  @ObservationIgnored private var stalls = 0
  @ObservationIgnored private var callbackTime: Date?
  private var persist: Bool {
    !CommandLine.arguments.contains("--live-check") && !CommandLine.arguments.contains("--check")
  }
  init() {
    if persist {
      expandStereo = UserDefaults.standard.bool(forKey: "expandMusic15")
      manualRouting = UserDefaults.standard.bool(forKey: "manualRouting18")
      lowDelay = UserDefaults.standard.object(forKey: "gameLowDelay18") as? Bool ?? true
    }
    if let saved = UserDefaults.standard.array(forKey: "eightLevels") as? [Double],
      saved.count == 8, saved.allSatisfy({ (-24...0).contains($0) })
    {
      trims = saved
    }
  }
  var systemID: UInt32? { (try? deviceManager.defaultOutputDevice())?.id }
  func applyEQ() {
    var clean = withEQ ? mix : Curve()
    clean.stage = Stage()
    clean.stage.enabled = false
    post.flags = 2048
    post.curve = clean
    post.commit()
  }
  func applyLevels() {
    if persist { UserDefaults.standard.set(trims, forKey: "eightLevels") }
    for i in 0..<8 {
      let mix = solo.map { $0 == i } ?? !muted.contains(i)
      busTrim(renderer.stage, Int32(i), mix ? Float(pow(10, trims[i] / 20)) : 0)
    }
  }
  func reset() {
    trims = Array(repeating: 0, count: 8)
    muted = []
    solo = nil
  }
  func request(_ s: Session) {
    guard !requesting && !running else { return }
    note = ""
    requesting = true
    token = UUID()
    let tag = token
    Task { @MainActor in
      let allowed = await AVCaptureDevice.requestAccess(for: .audio)
      guard self.token == tag && self.requesting else { return }
      self.requesting = false
      guard allowed else {
        self.note = "请在系统设置的麦克风权限中允许 Cloud Studio 读取虚拟声卡。"
        return
      }
      s.refresh()
      self.start(s)
    }
  }
  func start(_ s: Session) {
    guard !running, let source = card, let target = s.output, source.uid == Self.uid,
      source.inputChannelCount == 8 && source.outputChannelCount == 8
    else {
      note = "请检查 Cloud Studio 7.1 声卡和 HyperX 接收器。"
      return
    }
    guard s.hid?.link == 2 else {
      note = "请打开耳机并连接 2.4 GHz 接收器。"
      return
    }
    guard s.rate == 48000 else {
      note = "请在「音频 MIDI 设置」将耳机采样率设为 48 kHz。"
      return
    }
    guard let current = try? deviceManager.defaultOutputDevice() else {
      note = "找不到默认音频输出。"
      return
    }
    if current.id != target.id && current.id != source.id && useDefault {
      note = "请先将 HyperX 设为系统输出，或选择「仅指定游戏」。"
      return
    }
    guard renderer.prepare() else {
      note = "Apple HRTF 不可用，当前输出保持不变。"
      return
    }
    if VolumeRelay.isLinked(source.id) {
      let link = VolumeRelay(card: source.id, headset: target.id)
      guard link.attach() else {
        renderer.close()
        note = "暂时无法同步耳机音量，已保留原来的输出。请重新插入接收器。"
        return
      }
      relay = link
      linked = true
      link.changed = { [weak s] in s?.readHeadphoneLevel() }
      link.failed = { [weak self] in
        self?.stop()
        self?.note = "耳机音量同步中断，请重新连接耳机。"
      }
    }
    if s.active { s.stopAudio() }
    if s.cinema.playing { s.cinema.stop() }
    s.message = ""
    note = ""
    mix = s.curve
    syncExpansion()
    applyLevels()
    bridge.shortBuffer = lowDelay
    do {
      try bridge.start(source: source, destination: target)
      sourceID = source.id
      outputID = target.id
      headset = target
      algorithm = renderer.algorithm
      running = true
      stalls = 0
      lastCount = 0
      count = 0
      dropouts = 0
      routed = useDefault || current.id == source.id
      if routed && persist { UserDefaults.standard.set(target.uid, forKey: "gameOutputRestore") }
      if routed && current.id != source.id {
        guard Port(id: source.id, input: false).choose() else {
          stop()
          note = "系统拒绝切换默认输出，可改用「仅指定游戏」。"
          return
        }
      }
      callbackTime = Date()
      virtualIsDefault = systemID == source.id
    } catch {
      stop()
      note = "无法启动 7.1 音频通路。" + error.localizedDescription
    }
  }
  func stop() {
    relay?.detach()
    relay = nil
    linked = false
    token = UUID()
    requesting = false
    probe.stop()
    testing = false
    if running, let target = headset, let current = try? deviceManager.defaultOutputDevice(),
      current.uid == Self.uid
    {
      if let stillThere = try? deviceManager.device(uid: target.uid) {
        if !Port(id: stillThere.id, input: false).choose() { note = "请在系统声音设置中切回 HyperX。" }
      } else {
        note = "耳机已断开，请重新连接后切回 HyperX。"
      }
    }
    running = false
    routed = false
    bridge.stop()
    renderer.close()
    if persist, let current = try? deviceManager.defaultOutputDevice(), current.uid != Self.uid {
      UserDefaults.standard.removeObject(forKey: "gameOutputRestore")
    }
    sourceID = nil
    outputID = nil
    headset = nil
    levels = Array(repeating: 0, count: 10)
    lastInput = levels
    fieldLevels = Array(repeating: 0, count: 8)
    inputKind = 0
    solo = nil
    muted.removeAll()
    virtualIsDefault = card != nil && systemID == card?.id
  }
  func recover() {
    guard let previous = UserDefaults.standard.string(forKey: "gameOutputRestore"),
      let current = try? deviceManager.defaultOutputDevice()
    else { return }
    if current.uid == Self.uid {
      guard let old = try? deviceManager.device(uid: previous),
        Port(id: old.id, input: false).choose()
      else { return }
      note = "已恢复上次的耳机输出。"
    }
    UserDefaults.standard.removeObject(forKey: "gameOutputRestore")
  }
  func refresh(_ available: [AudioDevice], headphones: AudioDevice?, defaultID: UInt32?) {
    let item = available.first {
      $0.uid == Self.uid && $0.inputChannelCount == 8 && $0.outputChannelCount == 8
    }
    if card != item { card = item }
    if !running && persist && headphones != nil && defaultID == item?.id && item != nil
      && UserDefaults.standard.string(forKey: "gameOutputRestore") != nil
    {
      recover()
    }
    let owned = defaultID != nil && defaultID == item?.id
    if owned != virtualIsDefault { virtualIsDefault = owned }
    guard running else { return }
    if sourceID != item?.id || outputID != headphones?.id {
      stop()
      note = "设备已断开，已停止 7.1。"
      return
    }
    if routed && !owned && Date().timeIntervalSince(callbackTime ?? .distantPast) > 1.2 {
      stop()
      note = "系统输出已手动切换，已停止 7.1。"
    } else if owned {
      routed = true
    }
  }
  func meters() {
    guard running else { return }
    var values = [Float](repeating: 0, count: 10)
    busRead(renderer.stage, &values)
    inputKind = busMode(renderer.stage)
    if expandStereo || fieldLevels.contains(where: { $0 > 0 }) {
      var field = [Float](repeating: 0, count: 8)
      busField(renderer.stage, &field)
      fieldLevels = zip(field, fieldLevels).map { max(Double($0), $1 > 0.00001 ? $1 * 0.68 : 0) }
    } else {
      busField(renderer.stage, &fieldScratch)
    }
    lastInput = values.map { Double($0) }
    levels = zip(lastInput, levels).map { max($0, $1 * 0.68) }
    let d = bridge.diagnostics
    count = d.framesPlayed
    dropouts = d.dropouts
    latency = Double(d.latencyTargetFrames) / 48
  }
  func health(_ s: Session) {
    relay?.reconcile()
    guard running else { return }
    let progressed = bridge.diagnostics.framesPlayed
    stalls = progressed == lastCount ? stalls + 1 : 0
    lastCount = progressed
    if stalls >= 3 || errorCount > 3 || s.rate != 48000 || s.hid?.link == 0 {
      stop()
      note = "设备或音频流中断，7.1 处理已停止，请检查接收器和默认输出。"
    }
  }
  func test(_ lanes: [Int], simultaneous: Bool = false) {
    if testing {
      probe.stop()
      testing = false
      return
    }
    guard running, let id = sourceID, card?.id == id else { return }
    note = ""
    do {
      testing = true
      try probe.play(id, lanes: lanes, simultaneous: simultaneous) { [weak self] in
        self?.testing = false
      }
    } catch {
      testing = false
      note = "声道测试未启动。" + error.localizedDescription
    }
  }
}
