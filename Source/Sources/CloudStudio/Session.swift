import AVFoundation
import HX
import SwiftUI
import SystemAudioTap

enum HardwareEdit: Identifiable {
  case monitor(Bool)
  case level(Int)
  case prompt(Bool)
  case sleep(Int)
  case single(Int, Double)
  case equalizer([Double])
  var id: Int32 {
    switch self {
    case .level: return 68
    case .monitor: return 13
    case .prompt: return 11
    case .sleep: return 74
    case .single, .equalizer: return 95
    }
  }
  var value: Int32 {
    switch self {
    case .monitor(let v), .prompt(let v): return v ? 1 : 0
    case .sleep(let n), .level(let n): return Int32(n)
    case .single, .equalizer: return 0
    }
  }
  var label: String {
    switch self {
    case .level(let n): return "原声回放音量调至 \(n-6) 档"
    case .monitor(let b): return b ? "开启耳机原声回放" : "关闭耳机原声回放"
    case .prompt(let b): return b ? "使用语音提示" : "使用提示音"
    case .sleep(let n): return n == 0 ? "永不自动关机" : "闲置 \(n) 分钟后关机"
    case .single(let i, let db):
      return "只写入 \(Int(Curve.centers[i])) Hz · " + String(format: "%+.1f dB", db)
    case .equalizer(let g): return g.allSatisfy { $0 == 0 } ? "还原耳机里的调音" : "替换耳机里保存的调音"
    }
  }
  func send() -> Int32 {
    if case .single(let i, let db) = self { return hxSingleBand(Int32(i), db) }
    if case .equalizer(let g) = self { return g.count == 10 ? hxCommand(id, 0, g) : -1 }
    return hxCommand(id, value, nil)
  }
}
@MainActor @Observable final class Session {
  let cinema = Cinema()
  let game = GameBus()
  var page = 0
  var intro =
    !UserDefaults.standard.bool(forKey: "completedIntro15")
    && !CommandLine.arguments.contains(where: {
      ["--check", "--live-check", "--voice-page", "--game-page"].contains($0)
    })
  var bankReady = LocalCharacter.installed
  var download: Int?
  func getVoices() {
    guard LocalCharacter.available, download == nil else { return }
    download = 0
    Task {
      defer { download = nil }
      do {
        try await LocalCharacter.install { [weak self = self] count in
          await self?.progress(count)
        }
        bankReady = true
        message = ""
      } catch { message = "声线包还没下载好。请检查网络后重试，原来的变声效果仍可使用。" }
    }
  }
  private func progress(_ n: Int) { download = n }
  private var micRequest = 0
  func selectVoice(_ next: VoiceChange) {
    guard next.valid, next != change else { return }
    let resume = monitoring || asking
    if resume { stopMic() }
    change = next
    if resume { startMic() }
  }
  var output: AudioDevice?
  var input: AudioDevice?
  var virtual: AudioDevice?
  var outDefault = false
  var inDefault = false
  var left = 0.0
  var right = 0.0
  var volume = 0.0
  var gain = 0.0
  var hasChannels = false
  var canPlay = false
  var canRecord = false
  var outMute: Bool?
  var inMute: Bool?
  var rate = 0
  var hid: HXState?
  var busy = false
  var message = ""
  var lastWrite = ""
  var sentPrompt: String?
  var history: [BoardRecord] = []
  func record(_ edit: HardwareEdit) {
    let record: BoardRecord
    switch edit {
    case .equalizer(let gains): record = BoardRecord(values: gains, band: nil)
    case .single(let i, let db): record = BoardRecord(values: [db], band: i)
    default: return
    }
    history = Array(([record] + history).prefix(12))
    defaults.set(try? JSONEncoder().encode(history), forKey: "boardHistory12")
  }
  var pending: HardwareEdit?
  var lastScan: Date?
  var ready: Bool { hid?.link == 2 && !busy }
  var battery: String {
    guard let h = hid, h.percent >= 0 else { return "暂时读不到" }
    return "\(h.percent)%" + (h.charging == 1 ? " · 充电中" : "")
  }
  var link: String {
    guard let h = hid else { return "正在检查接收器" }
    if h.source == 3 { return "USB 本体 · 只读" }
    if h.status != 0 { return h.status == -1 ? "未找到接收器" : "暂时无法连接接收器" }
    switch h.link {
    case 2: return "已连接"
    case 0: return "耳机离线"
    default: return "连接状态未知"
    }
  }
  var active = false
  var monitoring = false
  var asking = false
  var virtualMode = false
  var frames: UInt64 = 0
  var latency = 0
  var peak = 0.0
  var micPeak = 0.0
  var selected = "平直"
  var custom: [String: Curve] = [:]
  var curve = Curve() {
    didSet {
      if curve != oldValue {
        game.mix = curve
        audio.curve = curve
        audio.commit()
        selected = "自定义"
        save()
      }
    }
  }
  var change = VoiceChange() { didSet { if change != oldValue { updateMic() } } }
  var voiceBuffer = 0
  var voiceDropouts: UInt64 = 0
  var micPreset = 0 { didSet { updateMic() } }
  var micBands = Curve() { didSet { updateMic() } }
  var highPass = false { didSet { updateMic() } }
  var presence = false { didSet { updateMic() } }
  var deesser = false { didSet { updateMic() } }
  var micEQ = true { didSet { updateMic() } }
  var denoise = false { didSet { updateMic() } }
  var gate = false { didSet { updateMic() } }
  var compressor = false { didSet { updateMic() } }
  var limiter = true { didSet { updateMic() } }
  var listenLevel = -18.0 { didSet { updateMic() } }
  let devices = CoreAudioDeviceManager(), audio = Processor(spatial: true), voice = Processor()
  @ObservationIgnored lazy var forwarder = HALAudioForwarder(processor: audio)
  @ObservationIgnored private var processes: CoreAudioProcessMonitor?
  var directNames: [String: String] = [:]
  var availableApps: [String: String] = [:]
  var fastBuffer = false
  var directError = false
  func chooseDirect(_ id: String, name: String?) {
    directNames[id] = name
    defaults.set(directNames, forKey: "directApps")
    refreshApps()
  }
  func refreshApps() {
    if processes == nil {
      processes = try? CoreAudioProcessMonitor { [weak self] in
        Task { @MainActor in self?.syncApps() }
      }
    }
    syncApps()
  }
  private func syncApps() {
    guard let list = processes?.processes() else { return }
    var items = [String: String]()
    for pr in list {
      if let name = pr.appName, let id = pr.bundleIDs.last, id != Bundle.main.bundleIdentifier,
        !id.isEmpty, !name.isEmpty
      {
        items[id] = name
      }
    }
    if items != availableApps { availableApps = items }
    let ids = list.filter { $0.bundleIDs.contains(where: { directNames[$0] != nil }) }.map(\.id)
      .sorted()
    route.setDirectProcesses(ids)
    directError = route.directProcesses != ids
  }
  @ObservationIgnored lazy var route = SystemAudioTapCoordinator(
    devices: devices, capture: CoreAudioTapSource(), forwarder: forwarder)
  @ObservationIgnored lazy var mic = HALAudioForwarder(processor: voice)
  @ObservationIgnored private var timer: Timer?
  @ObservationIgnored private var meter: Timer?
  @ObservationIgnored private var watch: AudioHardwareObservation?
  @ObservationIgnored private var queue = DispatchQueue(label: "local.cloudstudio.hid")
  private let defaults = UserDefaults.standard
  private var ticks = 0
  private var micDestination: UInt32 = 0
  private var micSource: UInt32 = 0
  init() {
    directNames = defaults.dictionary(forKey: "directApps") as? [String: String] ?? [:]
    fastBuffer = defaults.bool(forKey: "shortBuffer")
    if let data = defaults.data(forKey: "boardHistory12"),
      let items = try? JSONDecoder().decode([BoardRecord].self, from: data)
    {
      history = Array(items.filter { $0.valid }.prefix(12))
    }
    if let data = defaults.data(forKey: "voiceSettings12"),
      let v = try? JSONDecoder().decode(VoiceSettings.self, from: data), v.valid,
      !CommandLine.arguments.contains("--live-check")
    {
      if let effect = v.change, effect.valid, effect.persona == nil || LocalCharacter.available {
        change = effect
      }
      micPreset = v.preset
      micBands = v.curve
      micEQ = v.eq
      limiter = v.limiter
      highPass = v.highPass
      gate = v.gate
      denoise = v.denoise
      presence = v.presence
      deesser = v.deesser
      compressor = v.compressor
    }
    if let data = defaults.data(forKey: "userPresets"),
      let c = try? JSONDecoder().decode([String: Curve].self, from: data)
    {
      custom = c.filter { $0.value.valid }
    }
    if let data = defaults.data(forKey: "curve"),
      let c = try? JSONDecoder().decode(Curve.self, from: data), c.valid
    {
      curve = c
      audio.curve = c
      selected =
        Curve.factory.first { Curve(gains: $0.1) == c }?.0 ?? custom.first { $0.value == c }?.key
        ?? "自定义"
    }
  }
  @ObservationIgnored private var saveTask: Task<Void, Never>?
  @ObservationIgnored private var micTask: Task<Void, Never>?
  @ObservationIgnored private var unsavedVoice: VoiceSettings?
  private var testing: Bool {
    CommandLine.arguments.contains("--live-check") || CommandLine.arguments.contains("--check")
  }
  private func save() {
    guard !testing else { return }
    saveTask?.cancel()
    saveTask = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
      self?.flushCurve()
    }
  }
  private func flushCurve() {
    guard saveTask != nil else { return }
    saveTask?.cancel()
    saveTask = nil
    defaults.set(try? JSONEncoder().encode(curve), forKey: "curve")
  }
  private func flushMic() {
    guard let v = unsavedVoice else { return }
    unsavedVoice = nil
    micTask?.cancel()
    micTask = nil
    defaults.set(try? JSONEncoder().encode(v), forKey: "voiceSettings12")
  }
  func preset(_ key: String) {
    if let g = Curve.factory.first(where: { $0.0 == key })?.1 {
      curve = Curve(gains: g)
    } else if let c = custom[key] {
      curve = c
    }
    selected = key
  }
  func store(_ key: String, delete: Bool = false) {
    custom[key] = delete ? nil : curve
    selected = delete ? "自定义" : key
    defaults.set(try? JSONEncoder().encode(custom), forKey: "userPresets")
  }
  func start() {
    game.recover()
    refresh()
    poll()
    watch = try? devices.observeHardwareChanges { [weak self] in
      Task { @MainActor in
        self?.refresh()
        self?.poll()
      }
    }
    timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.tick() }
    }
    meter = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.meters() }
    }
  }
  func stop() {
    flushCurve()
    flushMic()
    cinema.stop()
    processes = nil
    watch = nil
    timer?.invalidate()
    meter?.invalidate()
    stopAudio()
    stopMic()
  }
  func meters() {
    game.meters()
    if active { peak = max(peak * 0.76, Double(enginePeak(audio.dsp))) }
    if monitoring {
      let diagnostic = mic.diagnostics
      voiceBuffer = Int(1000 * Double(diagnostic.latencyTargetFrames) / (mic.sampleRate ?? 48000))
      voiceDropouts = diagnostic.dropouts
    }
    if monitoring { micPeak = max(micPeak * 0.76, Double(enginePeak(voice.dsp))) }
  }
  func tick() {
    ticks += 1
    refresh()
    game.health(self)
    if ticks % ((hid?.link == 2 || hid?.source == 3) ? 30 : 6) == 0 { poll() }
    if active {
      if stageErrors(audio.binaural) > 5 {
        stopAudio()
        message = "空间音效中断，已恢复原声。可以试试省电模式。"
        return
      }
      if route.checkHealth() {
        stopAudio()
        message = "音频流中断，已恢复系统直出。"
        return
      }
      frames = route.diagnostics.framesPlayed
      latency = Int(
        1000 * Double(route.diagnostics.latencyTargetFrames) / (route.sampleRate ?? 48000))
    }
  }
  func poll() {
    if busy { return }
    busy = true
    queue.async {
      let state = hxRead()
      DispatchQueue.main.async {
        self.hid = state
        self.lastScan = Date()
        self.busy = false
      }
    }
  }
  func send(_ edit: HardwareEdit) {
    guard ready else {
      message = "先连接耳机并等待查询结束。"
      return
    }
    if edit.id == 95 { stopAudio() }
    busy = true
    lastWrite = "正在发送…"
    queue.async {
      let result = edit.send()
      DispatchQueue.main.async {
        let status: String
        switch result {
        case 1: status = "耳机已确认"
        case 0: status = edit.id == 95 ? "已发送 · 本型号未提供逐段回读" : "已发送，未获耳机确认"
        case -3: status = "读回值不匹配"
        default: status = "发送失败（\(result)），设置可能未完整应用"
        }
        if result == 0 || result == 1 {
          if case .prompt(let voice) = edit { self.sentPrompt = voice ? "语音" : "提示音" }
          self.record(edit)
        }
        self.lastWrite = edit.label + " · " + status
        self.message = self.lastWrite
        self.busy = false
        self.poll()
      }
    }
  }
  func refresh() {
    let outs = (try? devices.outputDevices()) ?? []
    let ins = (try? devices.inputDevices()) ?? []
    let o = outs.first { $0.name == modelName }
    let i = ins.first { $0.name == modelName }
    if output != o { output = o }
    if input != i { input = i }
    let v = outs.first { $0.name == "BlackHole 2ch" && $0.outputChannelCount == 2 }
    if virtual != v { virtual = v }
    let defaultID = try? devices.defaultOutputDevice()?.id
    game.refresh(outs, headphones: o, defaultID: defaultID)
    let od = o != nil && defaultID == o?.id
    let ind = i != nil && (try? devices.defaultInputDevice()?.id) == i?.id
    if cinema.playing && (!od || o?.id != cinema.device) {
      cinema.stop()
      message = "耳机输出已变更，已停止播放。"
    }
    if outDefault != od { outDefault = od }
    if inDefault != ind { inDefault = ind }
    if active {
      if !od {
        stopAudio()
        message = "输出设备已切换，已关闭系统音效。"
      } else {
        do {
          try route.reconcileAfterHardwareChange()
          if route.state == .inactive { stopAudio() }
        } catch {
          stopAudio()
          message = "采样率已改变，请重新开启系统音效。"
        }
      }
    }
    if monitoring && virtualMode && (try? devices.defaultOutputDevice()?.id) == v?.id {
      stopMic()
      message = "BlackHole 正被用作系统输出，已停止虚拟麦克风。"
    }
    if monitoring && (i?.id != micSource || (virtualMode ? v : o)?.id != micDestination) {
      stopMic()
      message = "音频设备已变化，已停止麦克风处理。"
    }
    if v == nil && virtualMode && !monitoring { virtualMode = false }
    if let o {
      let p = Port(id: o.id, input: false)
      let levels = p.levels
      rate = Int((try? devices.nominalSampleRate(uid: o.uid)) ?? 0)
      hasChannels = levels.count == 2
      canPlay = !levels.isEmpty
      left = levels.first ?? 0
      right = levels.last ?? 0
      volume = max(left, right)
      outMute = p.mute
    } else {
      canPlay = false
      outMute = nil
      hasChannels = false
      rate = 0
      volume = 0
    }
    if let i {
      let p = Port(id: i.id, input: true)
      let levels = p.levels
      canRecord = !levels.isEmpty
      gain = levels.first ?? 0
      inMute = p.mute
    } else {
      canRecord = false
      inMute = nil
      gain = 0
    }
  }
  func readHeadphoneLevel() {
    guard let device = output else { return }
    let p = Port(id: device.id, input: false)
    let values = p.levels
    guard let first = values.first else { return }
    left = first
    right = values.last ?? first
    volume = max(left, right)
    outMute = p.mute
  }
  func port(_ isMic: Bool) -> Port? {
    (isMic ? input : output).map { Port(id: $0.id, input: isMic) }
  }
  func choose(_ isMic: Bool) {
    if port(isMic)?.choose() != true { message = "切换失败，请检查系统声音设置。" }
    refresh()
  }
  func muted(_ isMic: Bool, _ yes: Bool) {
    if port(isMic)?.mute(yes) != true { message = "此设备没有可写的静音控制。" }
    refresh()
  }
  func adjust(_ n: Double, _ isMic: Bool = false, _ ch: Int = 0) {
    guard let p = port(isMic) else { return }
    var values = Array(repeating: n, count: p.channels.count)
    if !isMic && values.count == 2 {
      if ch == 1 {
        values[1] = right
      } else if ch == 2 {
        values[0] = left
      } else if volume > 0 {
        values = [left * n / volume, right * n / volume]
      }
    }
    guard p.set(values) else {
      message = "设备未接受音量设置。"
      refresh()
      return
    }
    if isMic {
      gain = n
    } else {
      left = values.first ?? 0
      right = values.last ?? 0
      volume = max(left, right)
    }
  }
  func stopAudio() {
    if game.running || game.requesting { game.stop() }
    route.deactivate()
    audio.releaseStage()
    active = false
    peak = 0
    frames = 0
    latency = 0
  }
  func startAudio() {
    if game.running || game.requesting {
      message = "请先停止 7.1 输出。"
      return
    }
    guard outDefault, let o = output else {
      message = "请将耳机设为系统输出。"
      return
    }
    do {
      forwarder.shortBuffer = fastBuffer
      if !directNames.isEmpty { refreshApps() }
      try route.activate(destinationUID: o.uid)
      active = true
      message =
        curve.stage.enabled && curve.stage.native && audio.binaural == nil
        ? "已自动切换到省电模式。" : ""
    } catch {
      stopAudio()
      message = "无法启用系统音效，请检查系统音频录制权限。\(error.localizedDescription)"
    }
  }
  func stopMic() {
    micRequest &+= 1
    mic.stop()
    voice.character = nil
    monitoring = false
    micPeak = 0
    asking = false
  }
  func updateMic() {
    var c = micPreset == 4 ? micBands : Curve.voice(micPreset)
    if !micEQ { c = Curve() }
    c.trim = virtualMode ? -6 : listenLevel
    voice.curve = c
    voice.change = change
    var flags: Int32 = 8
    if change.enabled { flags |= change.neural == nil ? 512 : 1024 }
    if gate { flags |= 1 }
    if compressor { flags |= 2 }
    if limiter { flags |= 4 }
    if denoise && rate == 48000 { flags |= 32 }
    if highPass { flags |= 64 }
    if presence { flags |= 128 }
    if deesser { flags |= 256 }
    if !CommandLine.arguments.contains("--live-check") && !CommandLine.arguments.contains("--check")
    {
      let v = VoiceSettings(
        preset: micPreset, curve: micBands, eq: micEQ, limiter: limiter, highPass: highPass,
        gate: gate, denoise: denoise, presence: presence, deesser: deesser, compressor: compressor,
        change: change)
      unsavedVoice = v
      micTask?.cancel()
      micTask = Task { [weak self] in
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        self?.flushMic()
      }
    }
    voice.flags = flags
    voice.commit()
  }
  func startMic() {
    guard !asking && !monitoring else { return }
    micRequest &+= 1
    let request = micRequest
    asking = true
    Task {
      let allowed = await AVCaptureDevice.requestAccess(for: .audio)
      guard asking, request == micRequest else { return }
      defer { if request == micRequest { asking = false } }
      guard allowed else {
        message = "请在系统设置的隐私与安全性中允许麦克风访问。"
        return
      }
      var loaded: LocalCharacter?
      if let id = change.neural {
        loaded = await Task.detached(priority: .userInitiated) { LocalCharacter(id) }.value
        guard asking, request == micRequest, change.neural == id else { return }
        guard loaded != nil else {
          bankReady = false
          message = "声线包不完整，请重新下载。麦克风已停止。"
          return
        }
      }
      if virtualMode && (try? devices.defaultOutputDevice()?.id) == virtual?.id {
        message = "请先把系统输出改为耳机，避免将其他声音送到通话应用。"
        return
      }
      guard let i = input, let o = virtualMode ? virtual : output else {
        message = "请检查麦克风和目标设备。"
        return
      }
      guard
        let inputRate = try? CoreAudioDeviceManager.nominalSampleRate(deviceID: i.id),
        let outputRate = try? CoreAudioDeviceManager.nominalSampleRate(deviceID: o.id),
        inputRate > 0, inputRate == outputRate
      else {
        message = "请在“音频 MIDI 设置”中将输入和目标设备设为相同采样率。"
        return
      }
      if loaded != nil && inputRate != 48000 {
        message = "请在「音频 MIDI 设置」将耳机和麦克风都设为 48,000 Hz，再开始变声。"
        return
      }
      voice.character = loaded
      updateMic()
      do {
        mic.shortBuffer = change.fast
        try mic.start(source: i, destination: o)
        if change.enabled && voice.voiceDelay == 0 {
          stopMic()
          message = "此采样率无法启动变声。为避免输出原声，已停止麦克风处理。"
          return
        }
        micDestination = o.id
        micSource = i.id
        monitoring = true
        message = ""
      } catch {
        stopMic()
        message = "无法启动麦克风。\(error.localizedDescription)"
      }
    }
  }
}

struct VoiceSettings: Codable {
  var preset: Int
  var curve: Curve
  var eq, limiter, highPass, gate, denoise, presence, deesser, compressor: Bool
  var change: VoiceChange?
  var valid: Bool { (0...4).contains(preset) && curve.valid && !curve.stage.enabled }
}
struct BoardRecord: Codable, Identifiable {
  var id = UUID()
  var time = Date()
  var values: [Double]
  var band: Int?
  var valid: Bool {
    ((band == nil && values.count == 10) || ((0...9).contains(band ?? -1) && values.count == 1))
      && values.allSatisfy { $0.isFinite && abs($0) <= 8 }
  }
  var description: String {
    if let band {
      return "\(Int(Curve.centers[band])) Hz  " + String(format: "%+.1f dB", values[0])
    }
    if values.allSatisfy({ $0 == 0 }) { return "平直  ·  十段 0 dB" }
    return values.map { String(format: "%+.1f", $0) }.joined(separator: "   ")
  }
}
