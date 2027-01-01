import AVFoundation
import AppKit
import HX
import SwiftUI
import SystemAudioTap

// Invoked by --live-check. No microphone or tap samples are written to disk.
// afplay is separate because our process is deliberately excluded from the tap.
@MainActor func liveCheck(_ s: Session) async {
  setbuf(stdout, nil)
  func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
  s.refresh()
  s.page = 3
  guard s.outDefault || CommandLine.arguments.contains("--mic-only"), s.rate == 48000,
    s.output != nil, s.input != nil
  else {
    print("No 48 kHz headset input/output")
    return
  }
  let h = hxRead()
  s.hid = h
  print(
    "link", h.link, "battery", h.percent, "source", h.source, "mic monitor", h.monitor, "timeout",
    h.minutes)
  guard h.link == 2 else { return }
  if CommandLine.arguments.contains("--character-check") {
    await validateCharacters(s)
    return
  }
  if CommandLine.arguments.contains("--volume-check") {
    await verifySharedVolume(s)
    return
  }
  if CommandLine.arguments.contains("--game-check") {
    await gameCheck(s)
    return
  }
  if CommandLine.arguments.contains("--virtual-check") {
    await validateLoop(s)
    return
  }
  if let index = CommandLine.arguments.firstIndex(of: "--silent-player"),
    index + 1 < CommandLine.arguments.count
  {
    await validatePlayer(s, CommandLine.arguments[index + 1])
    return
  }
  s.message = "自检中 · 将播放两段低音量测试音，只统计电平和帧数。"
  print("starting system audio")
  s.audio.curve = Curve()
  if CommandLine.arguments.contains("--short-buffer") { s.fastBuffer = true }
  if !CommandLine.arguments.contains("--mic-only") { s.startAudio() }
  print("system audio", s.active, s.message, s.audio.algorithm)
  let tone = Bundle.main.url(forResource: "Calibrate", withExtension: "wav")!
  if s.active {
    await pause(1500)
    for i in 0..<2 {
      var curve = Curve()
      curve.gains[5] = i == 0 ? 0 : -6
      curve.stage.enabled = i == 1
      if CommandLine.arguments.contains("--matrix") {
        curve.stage.matrix = 12
        print("matrix 7.1.4")
      }
      s.audio.curve = curve
      s.audio.commit()
      _ = enginePeak(s.audio.dsp)
      _ = engineRawPeak(s.audio.dsp)
      let before = s.route.diagnostics
      if !s.outDefault || (try? s.devices.defaultOutputDevice()?.id) != s.output?.id { break }
      let player = Process()
      player.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
      player.arguments = ["-v", "0.25", tone.path]
      do { try player.run() } catch { print("tone error", error.localizedDescription) }
      if i == 1 {
        for step in 0..<30 {
          curve.stage.azimuth = Double(step) * 3.0
          s.audio.curve = curve
          s.audio.commit()
          await pause(40)
        }
        await pause(280)
      } else {
        await pause(1500)
      }
      if player.isRunning { player.terminate() }
      let d = s.route.diagnostics
      print(
        "test", i, "capture", d.framesCaptured &- before.framesCaptured, "played",
        d.framesPlayed &- before.framesPlayed, "dropouts", d.dropouts, "peak raw",
        engineRawPeak(s.audio.dsp), "DSP", enginePeak(s.audio.dsp))
    }
    print("latency target frames", s.route.diagnostics.latencyTargetFrames)
    print(
      "native frames", stageFrames(s.audio.binaural), "render errors", stageErrors(s.audio.binaural)
    )
    s.stopAudio()
    s.audio.curve = s.curve
  }
  if CommandLine.arguments.contains("--output-only") { return }
  s.message = "自检中 · 将短暂试听麦克风。只统计电平和帧数，不保存录音。"
  s.page = 2
  s.listenLevel = -32
  print("starting mic")
  s.startMic()
  for _ in 0..<900 {
    if !s.asking { break }
    await pause(100)
  }
  print("mic", s.monitoring, s.message)
  if s.monitoring {
    for i in 0...4 {
      s.micPreset = i
      s.compressor = i > 0
      s.gate = i == 2
      s.highPass = i > 0
      s.presence = i == 1 || i == 3
      s.deesser = i >= 2
      s.micEQ = i != 0
      s.limiter = i != 0
      s.denoise = i >= 3
      if i == 4 {
        s.micBands.gains[5] = -2.5
        s.micBands.hz[5] = 1100
        s.micBands.q[5] = 1.2
      }
      let start = s.mic.diagnostics
      let windows = engineDenoised(s.voice.dsp)
      await pause(800)
      let d = s.mic.diagnostics
      print(
        "mic preset", i, "capture", d.framesCaptured &- start.framesCaptured, "played",
        d.framesPlayed &- start.framesPlayed, "dropouts", d.dropouts, "RNNoise",
        engineDenoised(s.voice.dsp) &- windows, "peak raw", engineRawPeak(s.voice.dsp), "DSP",
        enginePeak(s.voice.dsp))
    }
  }
  s.stopMic()
  print("finished", s.route.state, s.mic.isRunning)
}

// A test source clocked by the headset mic. Discard every microphone sample
// before injecting a synthetic 150 Hz harmonic series into the real voice path.
private final class ToneSource: RealtimeAudioProcessor {
  let effect = Processor()
  var n = 0
  func prepare(sampleRate: Double, channelCount: Int, maximumFrameCount: Int) {
    effect.flags = 8 | 512 | 4
    effect.change = VoiceChange(enabled: true, detail: false, fast: true, shift: 4, formant: 2)
    effect.curve.trim = -6
    effect.prepare(
      sampleRate: sampleRate, channelCount: channelCount, maximumFrameCount: maximumFrameCount)
  }
  func process(_ p: UnsafeMutablePointer<Float>, frameCount: Int, channelCount: Int) {
    for j in 0..<frameCount {
      let a = Double(n) * 2 * Double.pi * 150 / 48000
      p[2 * j] = Float(0.024 * sin(a) + 0.012 * sin(2 * a) + 0.005 * sin(3 * a))
      p[2 * j + 1] = p[2 * j]
      n += 1
    }
    effect.process(p, frameCount: frameCount, channelCount: 2)
  }
}

// The second HAL client reads the virtual mic. Its destination is always
// silence. Only level, crossing count and timing counters are retained.
private final class VoiceSink: RealtimeAudioProcessor {
  var n = 0, above = 0, first = 0, last = 0
  // Goertzel bank on the synthetic test only. No waveform is retained.
  var synthetic = false
  let bins = (0...128).map { 149.0 + 0.5 * Double($0) }
  let coeff = (0...128).map { 2 * cos(2 * Double.pi * (149.0 + 0.5 * Double($0)) / 12000.0) }
  var u = Array(repeating: 0.0, count: 129)
  var w = Array(repeating: 0.0, count: 129)
  var dominant: Double {
    var energy = 0.0
    var hz = 0.0
    for k in bins.indices {
      let mag = u[k] * u[k] + w[k] * w[k] - coeff[k] * u[k] * w[k]
      if mag > energy {
        energy = mag
        hz = bins[k]
      }
    }
    return hz
  }
  var prev: Float = 0, peak: Float = 0
  func prepare(sampleRate: Double, channelCount: Int, maximumFrameCount: Int) {}
  func process(_ p: UnsafeMutablePointer<Float>, frameCount: Int, channelCount: Int) {
    for j in 0..<frameCount {
      let sample = p[2 * j]
      p[2 * j] = 0
      p[2 * j + 1] = 0
      if n > 24000 {
        peak = max(peak, abs(sample))
        if synthetic && n % 4 == 0 && n <= 96000 {
          for k in bins.indices {
            let y = Double(sample) + coeff[k] * u[k] - w[k]
            w[k] = u[k]
            u[k] = y
          }
        }
        if prev <= 0 && sample > 0 {
          if above == 0 { first = n }
          last = n
          above += 1
        }
      }
      n += 1
      prev = sample
    }
  }
  var frequency: Double { last == first ? 0 : Double(above - 1) * 48000 / Double(last - first) }
}

@MainActor private func validateLoop(_ s: Session) async {
  guard let physical = s.input, let headphones = s.output, let loop = s.virtual,
    let source = try? s.devices.inputDevices().first(where: { $0.uid == loop.uid }),
    (try? s.devices.defaultOutputDevice()?.id) == headphones.id
  else {
    print("Virtual device or headset unavailable")
    return
  }
  print("loop rate", (try? s.devices.nominalSampleRate(uid: loop.uid)) ?? 0)
  s.message = "虚拟麦克风自检中。只统计帧数、频率和电平。"
  guard await AVCaptureDevice.requestAccess(for: .audio) else {
    print("Mic access denied")
    return
  }
  let tone = ToneSource()
  let meter = VoiceSink()
  meter.synthetic = true
  let sender = HALAudioForwarder(processor: tone)
  let receiver = HALAudioForwarder(processor: meter)
  sender.shortBuffer = true
  receiver.shortBuffer = true
  defer {
    sender.stop()
    receiver.stop()
    s.stopMic()
  }
  do {
    try receiver.start(source: source, destination: headphones)
    try sender.start(source: physical, destination: loop)
    try await Task.sleep(for: .milliseconds(2100))
    let a = sender.diagnostics
    let b = receiver.diagnostics
    receiver.stop()
    sender.stop()
    print(
      "synthetic 150 +4   virtual Hz", meter.dominant, "crossings", meter.frequency, "peak",
      meter.peak, "frames",
      a.framesPlayed, b.framesPlayed, "drops", a.dropouts, b.dropouts, "target",
      a.latencyTargetFrames)
    for detail in [false, true] {
      let levels = VoiceSink()
      let readback = HALAudioForwarder(processor: levels)
      defer { readback.stop() }
      try readback.start(source: source, destination: headphones)
      s.virtualMode = true
      s.change = VoiceChange(enabled: true, detail: detail)
      s.startMic()
      while s.asking { try await Task.sleep(for: .milliseconds(50)) }
      guard s.monitoring else {
        print("Mic failed", s.message)
        return
      }
      try await Task.sleep(for: .milliseconds(4200))
      let state = s.mic.diagnostics
      let received = readback.diagnostics
      readback.stop()
      s.stopMic()
      print(
        "Voice ms", s.voice.voiceDelay, "frames", state.framesCaptured, state.framesPlayed,
        "target", state.latencyTargetFrames, "drops", state.dropouts, "receiver",
        received.framesPlayed, received.dropouts, "peak", levels.peak)
    }
    print("loop complete")
  } catch { print(error.localizedDescription) }
}

@MainActor private func validatePlayer(_ s: Session, _ dir: String) async {
  guard let device = s.output?.id else { return }
  s.cinema.volume = 0
  for name in ["dca.mka", "truehd.mka", "dual.mkv", "7.1.4.wav"] {
    s.cinema.load(URL(fileURLWithPath: dir).appendingPathComponent(name))
    while s.cinema.loading { try? await Task.sleep(for: .milliseconds(30)) }
    if let last = s.cinema.tracks.last { s.cinema.selection = last.id }
    s.cinema.play(device)
    try? await Task.sleep(for: .milliseconds(650))
    print(name, "progress", s.cinema.position, s.cinema.status)
    s.cinema.pause()
    try? await Task.sleep(for: .milliseconds(120))
    s.cinema.pause()
    for _ in 0..<30 {
      if !s.cinema.playing { break }
      try? await Task.sleep(for: .milliseconds(100))
    }
    print("player end", s.cinema.status)
    s.cinema.stop()
  }
}

@MainActor private func validateCharacters(_ s: Session) async {
  guard let loop = s.virtual, let target = s.output,
    let source = try? s.devices.inputDevices().first(where: { $0.uid == loop.uid }),
    await AVCaptureDevice.requestAccess(for: .audio)
  else {
    print("Voice devices or access unavailable")
    return
  }
  let current = try? s.devices.defaultOutputDevice()?.id
  defer { s.stopMic() }
  s.page = 2
  s.virtualMode = true
  for id in 0..<4 {
    let sink = VoiceSink()
    let receiver = HALAudioForwarder(processor: sink)
    receiver.shortBuffer = true
    defer { receiver.stop() }
    do { try receiver.start(source: source, destination: target) } catch {
      print("Readback unavailable", error)
      return
    }
    s.selectVoice(VoiceChange(enabled: true, persona: id))
    if !s.asking && !s.monitoring { s.startMic() }
    while s.asking { try? await Task.sleep(for: .milliseconds(30)) }
    guard s.monitoring, s.voice.character != nil else {
      print("Voice failed", id, s.message)
      return
    }
    try? await Task.sleep(for: .milliseconds(2800))
    let d = s.mic.diagnostics
    let r = receiver.diagnostics
    receiver.stop()
    print(
      "Voice", id, "in", d.framesCaptured, "sent", d.framesPlayed, "received", r.framesPlayed,
      "drops", d.dropouts, r.dropouts, "target", d.latencyTargetFrames, "peak", sink.peak)
  }
  s.stopMic()
  print("Default output unchanged", current == (try? s.devices.defaultOutputDevice()?.id))
}
