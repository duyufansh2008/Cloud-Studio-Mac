import AppKit
import HX
import SwiftUI
import SystemAudioTap

@main struct StudioApp: App {
  @NSApplicationDelegateAdaptor(Delegate.self) var delegate
  @State private var s = Session()
  @AppStorage("showBatteryMenu") private var showBatteryMenu = true
  private var isChecking: Bool {
    CommandLine.arguments.contains("--check") || CommandLine.arguments.contains("--live-check")
  }
  var body: some Scene {
    Window("Cloud Studio", id: "main") {
      MainView(s: s)
        .onAppear {
          if CommandLine.arguments.contains("--check") {
            verify(s)
            exit(0)
          }
          if CommandLine.arguments.contains("--live-check") {
            NSApp.activate(ignoringOtherApps: true)
            delegate.session = s
            Task {
              await liveCheck(s)
              s.stop()
              NSApp.terminate(nil)
            }
            return
          }
          if CommandLine.arguments.contains("--voice-page") { s.page = 2 }
          if CommandLine.arguments.contains("--game-page") { s.page = 4 }
          s.start()
          if CommandLine.arguments.contains("--resume-game") {
            s.page = 4
            s.game.useDefault = true
            let pending = s.intro
            Task {
              for _ in 0..<45 {
                if s.hid?.link == 2 && s.game.card != nil && s.output != nil { break }
                try? await Task.sleep(for: .milliseconds(90))
              }
              guard NSApp.isRunning, !pending || s.intro, !s.game.running, !s.game.requesting else {
                return
              }
              s.game.request(s)
              for _ in 0..<100 {
                try? await Task.sleep(for: .milliseconds(100))
                if !s.game.requesting { break }
              }
              try? await Task.sleep(for: .seconds(2))
              let d = s.game.bridge.diagnostics
              print(
                "Game active", s.game.running, "routed", s.game.routed, "played", d.framesPlayed,
                "dropped", d.dropouts, "errors", s.game.errorCount, s.game.note, "input kind",
                s.game.inputKind)
              fflush(stdout)
            }
          }
          delegate.session = s
          NSApp.activate(ignoringOtherApps: true)
        }
        .onDisappear { s.stop() }
        .onReceive(
          NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)
        ) { _ in
          s.cinema.stop()
          s.stopMic()
          s.stopAudio()
        }
        .onReceive(
          NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
        ) { _ in
          s.refresh()
          s.poll()
        }
    }.defaultLaunchBehavior(.presented).defaultSize(width: 1050, height: 670).windowResizability(
      .contentMinSize
    )
    .commands {
      CommandGroup(replacing: .newItem) {}
      CommandGroup(replacing: .help) {
        Button("首次设置") { s.intro = true }.disabled(s.intro)
      }
      CommandMenu("音频") {
        Button("刷新设备") {
          s.poll()
          s.refresh()
        }.keyboardShortcut("r")
        Button("停止所有软件处理") {
          s.cinema.stop()
          s.stopMic()
          s.stopAudio()
        }.keyboardShortcut(".", modifiers: .command)
      }
    }
    MenuBarExtra(
      isInserted: Binding(
        get: { showBatteryMenu && !isChecking }, set: { if !isChecking { showBatteryMenu = $0 } })
    ) {
      Text("Cloud III S  ·  " + s.link)
      Text("电量  " + s.battery)
      Divider()
      Button("显示 Cloud Studio") {
        NSApp.activate(ignoringOtherApps: true)
        if let w = NSApp.windows.first(where: { $0.title == "Cloud Studio" }) {
          w.deminiaturize(nil)
          w.makeKeyAndOrderFront(nil)
        }
      }
      if s.active || s.monitoring || s.asking || s.cinema.playing || s.game.running
        || s.game.requesting
      {
        Button("停止软件处理") {
          s.cinema.stop()
          s.stopAudio()
          s.stopMic()
        }
      }
      Button("退出 Cloud Studio") { NSApp.terminate(nil) }
    } label: {
      if let n = s.hid?.percent, n >= 0 {
        Image(systemName: "headphones")
        Text("\(n)%").monospacedDigit()
      } else {
        Image(systemName: "headphones")
      }
    }
  }
}
@MainActor final class Delegate: NSObject, NSApplicationDelegate {
  var session: Session?
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationWillTerminate(_ notification: Notification) { session?.stop() }
}
@MainActor func verify(_ s: Session) {
  s.refresh()
  let h = hxRead()
  s.hid = h
  print(
    "HID status \(h.status) link \(h.link) battery \(h.percent) rate \(s.rate) output \(s.canPlay) mic \(s.canRecord) stereo \(s.hasChannels)"
  )
  var b = [UInt8](repeating: 0, count: 64)
  precondition(
    hxPacket(95, -350, 9, &b) == 0 && Array(b.prefix(10)) == [12, 2, 3, 0, 0, 95, 9, 254, 162, 1])
  precondition(hxPacket(95, 801, 0, &b) != 0 && hxPacket(7, 1, 0, &b) != 0)
  precondition(hxPacket(74, 0, 0, &b) == 0 && b[6] == 122 && b[7] == 192)
  precondition(hxPacket(74, 20, 0, &b) == 0 && b[6] == 4 && b[7] == 176)
  precondition(hxPacket(11, 1, 0, &b) == 0 && b[6] == 1 && b[5] == 11)
  precondition(hxPacket(13, 0, 0, &b) == 0 && b[6] == 0 && b[5] == 13)
  precondition(Set(sidebarOrder) == Set(pages.indices) && sidebarOrder.count == pages.count)
  precondition(pages[4].0 == "听音模式")
  let simulated = Session()
  precondition(simulated.listening == .music)
  simulated.curve.stage.enabled = true
  precondition(simulated.listening == .music)
  simulated.active = true
  precondition(simulated.listening == .space)
  simulated.game.requesting = true
  precondition(simulated.listening == .game)
  simulated.game.requesting = false
  simulated.active = false
  simulated.game.running = true
  precondition(simulated.listening == .game)
  simulated.game.running = false
  precondition(!simulated.listen(.game) && !simulated.listen(.space) && !simulated.listen(.music))
  precondition(!simulated.active && !simulated.game.running && !simulated.game.requesting)
  if let fixture = ProcessInfo.processInfo.environment["CINEMA_TEST_DIR"] {
    let base = URL(fileURLWithPath: fixture)
    let media = base.appendingPathComponent("dual.mkv")
    precondition(!simulated.acceptTrack([media]))
    simulated.page = 4
    precondition(!simulated.acceptTrack([base]) && !simulated.acceptTrack([media, media]))
    precondition(simulated.acceptTrack([media]))
    precondition(
      simulated.cinema.loading && !simulated.cinema.playing && !simulated.active
        && !simulated.game.requesting)
    simulated.cinema.dismiss()
    precondition(simulated.cinema.file == nil && !simulated.cinema.loading)
    print("Local track drop, no autoplay, dismissal PASS")
  }
  print("Listening modes and missing receiver PASS")
  let processor = Processor()
  for p in Curve.factory {
    processor.curve = Curve(gains: p.1)
    precondition(processor.curve.valid)
    processor.prepare(sampleRate: 48000, channelCount: 2, maximumFrameCount: 4096)
    var samples = (0..<8192).map { Float(sin(Double($0 / 2) * 2 * Double.pi * 1000 / 48000) * 0.1) }
    let orig = samples
    processor.process(&samples, frameCount: 4096, channelCount: 2)
    precondition(samples.allSatisfy { $0.isFinite && abs($0) <= 1 })
    if p.0 == "平直" { precondition(abs(samples[8100] - orig[8100]) < 0.0001) }
  }
  processor.curve = Curve()
  processor.curve.gains[5] = 6
  processor.prepare(sampleRate: 48000, channelCount: 2, maximumFrameCount: 4096)
  var signal = (0..<8192).map { Float(sin(Double($0 / 2) * 2 * Double.pi * 1000 / 48000) * 0.1) }
  processor.process(&signal, frameCount: 4096, channelCount: 2)
  let ratio = signal.suffix(2048).max()! / 0.1
  precondition(abs(ratio - 1.995) < 0.005)
  print("Packets and DSP PASS. 1 kHz +6 dB ratio \(ratio)")
  for k in 0...3 {
    processor.curve = Curve.voice(k)
    processor.flags = 15
    processor.prepare(sampleRate: 48000, channelCount: 2, maximumFrameCount: 4096)
    var samples = (0..<8192).map { Float(sin(Double($0) * 0.01) * 0.8) }
    processor.process(&samples, frameCount: 4096, channelCount: 2)
    precondition(
      samples.allSatisfy { $0.isFinite && abs($0) <= 0.801 } && samples[7000] == samples[7001])
  }
  func micRatio(_ fx: Int32, _ hz: Double) -> Float {
    processor.flags = 8 | fx
    processor.curve = Curve()
    processor.prepare(sampleRate: 48000, channelCount: 2, maximumFrameCount: 4096)
    var samples = [Float](repeating: 0, count: 8192)
    for i in 0..<4096 {
      let v = Float(0.2 * sin(2 * Double.pi * hz * Double(i) / 48000))
      samples[i * 2] = v
      samples[i * 2 + 1] = v
    }
    processor.process(&samples, frameCount: 4096, channelCount: 2)
    return (samples.suffix(2048).max() ?? 0) / 0.2
  }
  let low = micRatio(64, 40)
  let bright = micRatio(128, 3200)
  let sibilance = micRatio(256, 7000)
  precondition(
    low > 0.20 && low < 0.27 && bright > 1.39 && bright < 1.43 && sibilance > 0.25
      && sibilance < 0.5)
  _ = micRatio(32, 1000)
  precondition(engineDenoised(processor.dsp) == 8)
  print("Mic chain PASS. HPF, presence, de-esser ratios", low, bright, sibilance)

  processor.curve = Curve(stage: Stage(enabled: true))
  processor.flags = 0
  processor.prepare(sampleRate: 48000, channelCount: 2, maximumFrameCount: 4096)
  var impulse = [Float](repeating: 0, count: 8192)
  impulse[4096] = 0.6
  processor.process(&impulse, frameCount: 4096, channelCount: 2)
  let cross = (2048..<2200).first { abs(impulse[$0 * 2 + 1]) > 0.00001 }
  precondition(cross == 2063 && impulse[4096] > 0.4 && impulse[4097] == 0)
  print("Stereo crossfeed PASS. Impulse delay 15 frames")
  let native = Processor(spatial: true)
  native.curve = Curve(stage: Stage(enabled: true, angle: 60, room: 0, distance: 1.2))
  var ratios = [Double]()
  for side in 0...1 {
    native.prepare(sampleRate: 48000, channelCount: 2, maximumFrameCount: 4096)
    if native.binaural == nil {
      print("Apple unavailable, falling back")
      break
    }
    var test = [Float](repeating: 0, count: 8192)
    for i in 0..<4096 {
      test[2 * i + side] = Float(0.08 * sin(2 * Double.pi * 2000 * Double(i) / 48000))
    }
    native.process(&test, frameCount: 4096, channelCount: 2)
    var energy = [0.0, 0.0]
    for i in 4096..<8192 { energy[i % 2] += Double(test[i] * test[i]) }
    ratios.append(10 * log10(energy[0] / energy[1]))
    precondition(stageErrors(native.binaural) == 0 && stageFrames(native.binaural) == 4096)
  }
  if ratios.count == 2 {
    precondition(ratios[0] > 3 && ratios[1] < -3)
    print(native.algorithm, "stereo 2 kHz L/R dB", ratios)
  }
  checkDiscrete(s)
  validate15()
  stressSurround()
  do { try validateAudio13() } catch {
    print("Validation error", error)
    exit(1)
  }
  #if DEBUG
    if CommandLine.arguments.contains("--same-level") {
      for mic in [false, true] {
        if let p = s.port(mic) {
          let old = p.levels
          let muted = p.mute
          guard !old.isEmpty, let muted else { continue }
          let v = p.set(old)
          let m = p.mute(muted)
          usleep(120000)
          print(
            "Input", mic, "unchanged gain", old == p.levels, "unchanged mute", muted == p.mute,
            "HAL write success", v, m)
        }
      }
    }
  #endif
  #if DEBUG
    if let dir = ProcessInfo.processInfo.environment["PREVIEW_DIR"] {
      for i in 0...(pages.count + 6) {
        let s = i > pages.count ? simulated : s
        s.intro = i == pages.count
        s.page = i % pages.count
        if i == 2 {
          s.change = VoiceChange(enabled: true, persona: LocalCharacter.available ? 0 : nil)
        }
        if i > pages.count {
          // Synthetic preview data only. No hardware, playback or saved preferences.
          s.message = ""
          let sample = i - pages.count
          s.page = sample == 3 ? 0 : sample == 4 ? 2 : sample == 6 ? 1 : 4
          s.hid = HXState()
          s.hid?.link = 2
          s.hid?.percent = 80
          s.hid?.minutes = 30
          s.hid?.prompt = 1
          s.hid?.monitor = 0
          s.virtual = AudioDevice(
            id: 0, uid: "demo-virtual", name: "BlackHole 2ch", outputChannelCount: 2,
            inputChannelCount: 2)
          s.input = AudioDevice(
            id: 0, uid: "test-input", name: modelName, outputChannelCount: 0, inputChannelCount: 1)
          s.canRecord = true
          s.gain = 0.7
          s.inDefault = true
          s.inMute = false
          s.hasChannels = true
          s.left = 0.3
          s.right = 0.3
          s.rate = 48000
          s.change = VoiceChange(enabled: true, persona: LocalCharacter.available ? 0 : nil)

          s.output = AudioDevice(id: 0, uid: "demo", name: modelName, outputChannelCount: 2)
          s.canPlay = true
          s.volume = 0.3
          s.outMute = false
          s.outDefault = sample != 1
          s.active = sample == 2
          if sample == 2 { s.curve.stage.matrix = 12 }
          if sample == 6 { s.preset("均衡") }
          s.game.running = !s.outDefault
          s.game.routed = s.game.running
          s.game.inputKind = 2
          s.game.expandStereo = true
          s.game.levels = [0.31, 0.37, 0, 0, 0, 0, 0, 0, 0.3, 0.35]
          s.game.fieldLevels = [0.31, 0.37, 0.23, 0.09, 0.18, 0.17, 0.11, 0.13]
        }
        let view = NSHostingView(
          rootView: MainView(s: s).frame(width: 1050, height: 670).environment(\.colorScheme, .dark)
        )
        view.frame = NSRect(x: 0, y: 0, width: 1050, height: 670)
        view.layoutSubtreeIfNeeded()
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
          view.cacheDisplay(in: view.bounds, to: rep)
          try? rep.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: dir + "/page\(i).png"))
        }
      }
    }
  #endif
}
