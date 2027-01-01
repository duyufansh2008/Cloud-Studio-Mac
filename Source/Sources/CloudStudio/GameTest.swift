import AVFoundation
import Foundation
import HX
import SystemAudioTap

// Explicit --live-check --game-check only. Requires HyperX to be the
// current output. Nothing is recorded or transmitted out of this Mac.
@MainActor func gameCheck(_ s: Session) async {
  let bus = s.game
  s.page = 4
  s.message = "正在验证 7.1 声卡。独立测试音会依次经过各声道，完成后恢复耳机输出。"
  print(
    "card", bus.card?.name ?? "-", bus.card?.inputChannelCount ?? 0,
    bus.card?.outputChannelCount ?? 0)
  guard let card = bus.card, let headset = s.output, bus.systemID == headset.id else {
    print("no card or default")
    return
  }
  guard await AVCaptureDevice.requestAccess(for: .audio) else {
    print("no mic access")
    return
  }
  func wait(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
  bus.withEQ = false
  bus.reset()
  for system in [false, true] {
    if system && !CommandLine.arguments.contains("--switch-check") { break }
    guard !system || bus.systemID == headset.id else { return }
    var source: Process?
    defer {
      if let source, source.isRunning { source.terminate() }
      bus.stop()
      if bus.systemID == card.id { _ = Port(id: headset.id, input: false).choose() }
    }
    bus.useDefault = system
    bus.start(s)
    guard bus.running else {
      print("Cannot open", bus.note)
      return
    }
    await wait(500)
    print(
      "7.1", bus.algorithm, "system", system, "default target OK",
      bus.systemID == (system ? card.id : headset.id))
    if bus.systemID != (system ? card.id : headset.id) { return }
    if system, let index = CommandLine.arguments.firstIndex(of: "--caf"),
      index + 1 < CommandLine.arguments.count
    {
      let file = URL(fileURLWithPath: CommandLine.arguments[index + 1])
      guard let audio = try? AVAudioFile(forReading: file), audio.fileFormat.channelCount == 8
      else {
        print("missing fixture")
        return
      }
      let afplay = Process()
      afplay.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
      afplay.arguments = ["-v", "0.6", file.path]
      do { try afplay.run() } catch {
        print("afplay failed", error)
        return
      }
      source = afplay
    } else {
      bus.test(Array(0..<8))
    }
    var seen = [Int]()
    var pin = Array(repeating: 0.0, count: 8)
    var power = Array(repeating: [0.0, 0.0], count: 8)
    var interference = Array(repeating: 0.0, count: 8)
    let start = Date()
    var after = 0
    while Date().timeIntervalSince(start) < 8.5 {
      await wait(25)
      bus.meters()
      if let source { if !source.isRunning { after += 1 } } else if !bus.testing { after += 1 }
      if after > 6 { break }
      let v = bus.lastInput
      guard let k = (0..<8).max(by: { v[$0] < v[$1] }), v[k] > 0.00012 else { continue }
      if seen.last != k { seen.append(k) }
      pin[k] = max(pin[k], v[k])
      for j in 0..<8 where k != j { interference[k] = max(interference[k], v[j]) }
      for j in 0...1 { power[k][j] += v[8 + j] * v[8 + j] }
    }
    var verified = seen == Array(0..<8)
    for k in 0..<8 {
      let lr = 10 * log10((power[k][0] + 1e-18) / (power[k][1] + 1e-18))
      print(GameLane.id[k], "input", pin[k], "leak", interference[k], "peak energy L/R dB", lr)
      if pin[k] < 0.00012 || interference[k] > 0.00005 || power[k][0] + power[k][1] < 1e-10 {
        verified = false
      }
      if [0, 4, 6].contains(k) && lr < 0.5 { verified = false }
      if [1, 5, 7].contains(k) && lr > -0.5 { verified = false }
    }
    if !system {
      bus.test(Array(0..<8), simultaneous: true)
      var peaks = [Double](repeating: 0, count: 8)
      var together = 0
      for _ in 0..<90 {
        await wait(25)
        bus.meters()
        if bus.lastInput.prefix(8).allSatisfy({ $0 > 0.0003 }) { together += 1 }
        for i in 0..<8 { peaks[i] = max(peaks[i], bus.lastInput[i]) }
        if !bus.testing { break }
      }
      let correct =
        together > 10
        && peaks.enumerated().allSatisfy {
          abs($0.element - 0.0008 * Double($0.offset + 1)) < 0.00004
        }
      print("8 simultaneous snapshots", together, "peaks", peaks, "correct", correct)
      verified = verified && correct
    }
    let diag = bus.bridge.diagnostics
    print(
      "order", seen, "valid", verified, "buffer", diag.latencyTargetFrames, "capture",
      diag.framesCaptured, "play", diag.framesPlayed, "dropouts", diag.dropouts, "dropped",
      diag.droppedFrames, "render errors", bus.errorCount, "rendered",
      stageFrames(bus.renderer.stage))
    s.stopAudio()
    await wait(440)
    print("RESTORED", bus.systemID == headset.id)
    s.refresh()
  }
}

// Independent unit test of the capture order, gain ramp and mute/solo.
// Instrument the Apple renderer only, without opening an output device.
@MainActor func checkDiscrete(_ s: Session) {
  let bus = s.game
  guard bus.renderer.prepare() else {
    print("HRTF unavailable")
    return
  }
  defer { bus.renderer.close() }
  bus.reset()
  let stage = bus.renderer.stage
  var baseline = [Double]()
  func level(_ lane: Int) -> Double {
    var energy = 0.0
    var x = [Float](repeating: 0, count: 4096)
    var out = [Float](repeating: 0, count: 1024)
    var probes = [Float](repeating: 0, count: 10)
    busRead(stage, &probes)
    for block in 0..<32 {
      for j in 0..<512 {
        let hz: Double = lane == 3 ? 80 : 1800
        x[8 * j + lane] = Float(0.035 * sin((Double(512 * block + j) * 2 * Double.pi * hz) / 48000))
      }
      bus.renderer.renderEight(x, into: &out, frames: 512)
      if block >= 24 { for v in out { energy += Double(v * v) } }
    }
    busRead(stage, &probes)
    for i in 0..<8 { precondition(i == lane ? probes[i] > 0.034 : probes[i] == 0) }
    return energy
  }
  for i in 0..<8 { baseline.append(level(i)) }
  precondition(baseline.allSatisfy { $0 > 0.0001 })
  bus.trims[6] = -6
  let delta = 10 * log10(level(6) / baseline[6])
  bus.muted.insert(6)
  let mute = level(6) / baseline[6]
  bus.solo = 4
  let rejection = level(2) / baseline[2]
  let pass = level(4) / baseline[4]
  print("7.1 trim dB", delta, "muted", mute, "solo blocked", rejection, "solo pass", pass)
  precondition(abs(delta + 6) < 0.35 && mute < 0.0001 && rejection < 0.0001 && abs(pass - 1) < 0.03)
  precondition(stageErrors(stage) == 0)
  bus.reset()
}

// Explicit diagnostic only. Non-interactive tests never write volume.
@MainActor func verifySharedVolume(_ s: Session) async {
  guard let output = s.output, let card = s.game.card, s.outDefault, VolumeRelay.isLinked(card.id)
  else {
    print("Volume prerequisites failed")
    return
  }
  let h = Port(id: output.id, input: false)
  let r = Port(id: card.id, input: false)
  let initial = h.levels
  guard initial.count == 2, initial.allSatisfy({ $0 <= 0.3 && $0 > 0.25 }), h.mute == false,
    r.mute == false,
    (r.levels.first ?? 2) <= 0.30
  else {
    print("Unsafe initial levels, skipped")
    return
  }
  guard await AVCaptureDevice.requestAccess(for: .audio) else {
    print("Permission needed")
    return
  }
  let bus = s.game
  bus.useDefault = true
  bus.withEQ = false
  bus.expandStereo = false
  bus.reset()
  bus.start(s)
  func delay(_ n: Int) async { try? await Task.sleep(for: .milliseconds(n)) }
  defer {
    bus.stop()
    _ = h.set(initial)
    _ = r.set([initial.max()!])
    _ = h.mute(false)
    _ = r.mute(false)
    print("Restored direct", bus.systemID == output.id)
  }
  guard bus.running, bus.linked, bus.routed else {
    print("Unable to link", bus.note)
    return
  }
  await delay(1400)
  var ok = true
  func check(_ caption: String, _ goal: Double, _ mute: Bool = false) {
    let h1 = h.levels
    let r1 = r.levels
    let match =
      h1.count == 2 && r1.count == 1 && (h1 + r1).allSatisfy { $0 <= 0.3 && abs($0 - goal) < 0.001 }
      && h.mute == mute && r.mute == mute
    print(caption, "headset", h1, "card", r1, "mute", h.mute == true, r.mute == true, "pass", match)
    if !match { ok = false }
  }
  check("start", initial.max()!)
  for x in [0.16, 0.24, 0.295] {
    guard r.set([x]) else { return }
    await delay(240)
    check("from Mac", x)
  }
  for x in [0.22, 0.295] {
    guard h.set([x, x]) else { return }
    await delay(240)
    check("from headset", x)
  }
  _ = r.mute(true)
  await delay(280)
  check("mute from Mac", 0.295, true)
  _ = h.mute(false)
  await delay(280)
  check("unmute from headset", 0.295)
  guard ok else {
    print("Volume sync needs review")
    return
  }
  bus.test(Array(0..<8), simultaneous: true)
  var matches = 0
  for _ in 0..<85 {
    await delay(30)
    bus.meters()
    if (0..<8).allSatisfy({ abs(bus.lastInput[$0] - 0.0008 * Double($0 + 1)) < 0.000035 }) {
      matches += 1
    }
    if !bus.testing { break }
  }
  check("end", 0.295)
  let d = bus.bridge.diagnostics
  print(
    "8ch full-level intervals", matches, "dropouts", d.dropouts, "dropped", d.droppedFrames,
    "render errors", bus.errorCount, "frames", d.framesPlayed)
  print(
    "VOLUME PASS",
    ok && matches > 10 && d.dropouts == 0 && d.droppedFrames == 0 && bus.errorCount == 0)
}
