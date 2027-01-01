import Foundation
import HX

// Only called on explicit --check. No output or input device is started here.
func validateAudio13() throws {
  let v = Processor()
  let sr = 48000.0
  for detail in [false, true] {
    var slowest = 0.0
    var total = 0.0
    for preset in VoiceChange.presets {
      v.flags = 8 | 512 | 4
      v.change = VoiceChange(
        enabled: true, detail: detail, fast: true, shift: preset.1, formant: preset.2,
        robot: preset.3)
      v.prepare(sampleRate: sr, channelCount: 2, maximumFrameCount: 4096)
      precondition(v.voiceDelay > 0)
      var blocks = 0
      var energy = 0.0
      for i in 0..<120 {
        var buf = [Float](repeating: 0, count: 1024)
        for j in 0..<512 {
          let a = 2 * Double.pi * 150 * Double(512 * i + j) / sr
          let z = Float(0.06 * sin(a) + 0.03 * sin(2 * a) + 0.014 * sin(4 * a))
          buf[j * 2] = z
          buf[j * 2 + 1] = z
        }
        let start = DispatchTime.now().uptimeNanoseconds
        v.process(&buf, frameCount: 512, channelCount: 2)
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        slowest = max(ms, slowest)
        total += ms
        var sum = 0.0
        for j in 0..<512 {
          let y = buf[2 * j]
          precondition(y.isFinite && abs(y) <= 0.801 && y == buf[2 * j + 1])
          sum += Double(y * y)
        }
        if sum > 0.0001 { blocks += 1 }
        energy += sum
      }
      precondition(energy > 0.01 && blocks > 106)
      print("Voice", preset.0, "delay", v.voiceDelay, "ms blocks", blocks, "energy", energy)
    }
    print("Voice CPU wall ms/512", total / 720, "slowest", slowest)
    for size in [128, 361, 512, 4096] {
      for semi in [0.0, -4.0, 4.0] {
        v.flags = 8 | 512
        v.change = VoiceChange(
          enabled: true, detail: detail, fast: true, shift: semi, formant: semi * 0.5)
        v.prepare(sampleRate: sr, channelCount: 2, maximumFrameCount: 4096)
        var y = [Float]()
        while y.count < 22000 {
          var x = [Float](repeating: 0, count: size * 2)
          if y.count <= 9000 && y.count + size > 9000 { x[2 * (9000 - y.count)] = 0.1 }
          v.process(&x, frameCount: size, channelCount: 2)
          for j in 0..<size { y.append(abs(x[2 * j])) }
        }
        let peak = y.firstIndex(of: y.max()!)! - 9000
        precondition(abs(peak - (detail ? 2048 : 1536)) <= 1, "Unexpected impulse delay \(peak)")
      }
    }
    v.flags = 8 | 512 | 32 | 1 | 2 | 4 | 64 | 128 | 256
    v.prepare(sampleRate: sr, channelCount: 2, maximumFrameCount: 4096)
    for _ in 0..<30 {
      var buf = [Float](repeating: 0.05, count: 1024)
      v.process(&buf, frameCount: 512, channelCount: 2)
      precondition(buf.allSatisfy { $0.isFinite && abs($0) <= 0.801 })
    }
    precondition(engineDenoised(v.dsp) == 32)
  }
  print("PASS 24 impulses and combined mic effects")
  let sp = Processor(spatial: true)
  for rate in [44100.0, 48000.0, 96000.0] {
    sp.curve.stage.enabled = true
    sp.prepare(sampleRate: rate, channelCount: 2, maximumFrameCount: 4096)
    guard sp.binaural != nil else {
      print("Apple HRTF unavailable")
      continue
    }
    for mix in [2, 8, 12, 2] {
      sp.curve.stage.matrix = mix
      sp.commit()
      var e = 0.0
      for i in 0..<22 {
        var block = (0..<1024).map { j in
          Float(0.07 * sin(Double(i * 1024 + j) * 0.05)) * (j % 2 == 0 ? 1 : -0.4)
        }
        sp.process(&block, frameCount: 512, channelCount: 2)
        precondition(block.allSatisfy { $0.isFinite && abs($0) <= 1 })
        for sample in block { e += Double(sample * sample) }
      }
      print("Matrix", rate, sp.algorithm, mix, "power", e)
      precondition(e > 0.01 && stageErrors(sp.binaural) == 0)
    }
  }
  if let dir = ProcessInfo.processInfo.environment["CINEMA_TEST_DIR"] {
    for filename in [
      "ac3.mka", "eac3.mka", "dca.mka", "truehd.mka", "stereo.wav", "7.1.wav", "7.1.4.wav",
      "dual.mkv",
    ] {
      let url = URL(fileURLWithPath: dir).appendingPathComponent(filename)
      let (tracks, seconds) = try Decoder.probe(url)
      precondition(tracks.count == (filename == "dual.mkv" ? 2 : 1) && seconds > 0)
      for track in tracks {
        var count = 0
        var energy = 0.0
        var algorithm: Int32 = 0
        let start = tracks.count > 1 ? 0.6 : 0.0
        try Decoder.render(url, track, CinemaMix(), start, opened: { _ in }) { pcm, alg in
          algorithm = alg
          count += pcm.count / 2
          for z in pcm {
            precondition(z.isFinite && abs(z) <= 1)
            energy += Double(z * z)
          }
        }
        print(
          "Media", filename, track.id, track.name, track.layout, count, "algorithm", algorithm,
          "power", energy)
        precondition(
          count > 42000 && count < 80000 && energy > 0.1 && (track.channels == 2 || algorithm > 0))
      }
    }
  }
}

func validate15() {
  let g = GameRenderer()
  precondition(g.prepare())
  for i in 0..<8 { busTrim(g.stage, Int32(i), 1) }
  defer { g.close() }
  let n = 512
  var src = Array(repeating: Float.zero, count: 8 * n)
  var output = Array(repeating: Float.zero, count: 2 * n)
  var raw = [Float](repeating: 0, count: 10)
  var field = [Float](repeating: 0, count: 8)
  for i in 0..<n {
    src[8 * i] = Float(0.03 * sin(Double(i) * 0.054))
    src[8 * i + 1] = Float(0.02 * cos(Double(i) * 0.028))
  }
  func frames(_ blocks: Int) {
    for _ in 0..<blocks {
      g.renderEight(src, into: &output, frames: n)
      precondition(output.allSatisfy { $0.isFinite && abs($0) <= 1 })
      busRead(g.stage, &raw)
      busField(g.stage, &field)
    }
  }
  frames(20)
  precondition(busMode(g.stage) == 1 && field.dropFirst(2).allSatisfy { $0 == 0 })
  busStereo(g.stage, 1)
  frames(12)
  precondition(
    busMode(g.stage) == 2 && raw[2..<8].allSatisfy { $0 == 0 } && field.allSatisfy { $0 > 0.00001 })
  print("Stereo music: input", raw.prefix(8), "spatial speakers", field)
  src[6] = 0.075
  frames(1)
  precondition(busMode(g.stage) == 3 && zip(field, raw).allSatisfy { abs($0 - $1) < 0.000001 })
  src[6] = 0
  frames(140)
  precondition(busMode(g.stage) == 3 && field.dropFirst(2).allSatisfy { $0 == 0 })
  frames(250)
  precondition(busMode(g.stage) == 2 && field.allSatisfy { $0 > 0.00001 })
  busStereo(g.stage, 0)
  frames(10)
  precondition(
    busMode(g.stage) == 1 && field.dropFirst(2).allSatisfy { $0 == 0 } && stageErrors(g.stage) == 0)
  print("Discrete override, quiet hold, expansion resume and bypass pass")
  let proc = Processor()
  proc.flags = 8 | 1024 | 4
  proc.prepare(sampleRate: 48000, channelCount: 2, maximumFrameCount: 512)
  var silence = Array(repeating: Float(0.15), count: 1024)
  proc.process(&silence, frameCount: 512, channelCount: 2)
  precondition(silence.allSatisfy { $0 == 0 })
  if !LocalCharacter.installed {
    print("No local character bank, skipping character checks")
    return
  }
  for id in 0..<4 {
    proc.change = VoiceChange(enabled: true, persona: id)
    proc.character = LocalCharacter(id)
    proc.prepare(sampleRate: 48000, channelCount: 2, maximumFrameCount: 1024)
    precondition(proc.voiceDelay > 0)
    var energy = 0.0
    var loc = 0
    for k in 0..<160 {
      let frames = [64, 128, 511, 480, 1024, 257][k % 6]
      var audio = [Float](repeating: 0, count: frames * 2)
      for i in 0..<frames {
        let t = Double(loc + i) / 48000.0
        let a = 2 * Double.pi * 156 * t + 3 * sin(23 * t)
        audio[2 * i] = Float(0.10 * sin(a) + 0.04 * sin(2 * a) + 0.02 * sin(3 * a))
      }
      proc.process(&audio, frameCount: frames, channelCount: 2)
      precondition(audio.allSatisfy { $0.isFinite && abs($0) <= 1 })
      energy += audio.reduce(0.0) { $0 + Double($1 * $1) }
      loc += frames
    }
    print("Neural stream", id, "frames", loc, "energy", energy)
    precondition(energy > 0.001)
  }
}

func stressSurround() {
  let render = GameRenderer()
  precondition(render.prepare())
  defer { render.close() }
  for i in 0..<8 { busTrim(render.stage, Int32(i), 1) }
  let post = Processor()
  post.curve = Curve(gains: Array(repeating: 8, count: 10))
  post.flags = 2048
  post.prepare(sampleRate: 48000, channelCount: 2, maximumFrameCount: 512)
  var source = Array(repeating: Float.zero, count: 4096)
  var out = Array(repeating: Float.zero, count: 1024)
  var a: Float = 0
  var b: Float = 0
  for block in 0..<90 {
    for j in 0..<512 {
      let y = Float(0.98 * sin(Double(block * 512 + j) * 2 * Double.pi * 280 / 48000))
      for c in 0..<8 { source[j * 8 + c] = y }
    }
    render.renderEight(source, into: &out, frames: 512)
    precondition(out.allSatisfy { $0.isFinite && abs($0) < 0.967 })
    a = max(a, out.map { abs($0) }.max()!)
    post.process(&out, frameCount: 512, channelCount: 2)
    precondition(out.allSatisfy { $0.isFinite && abs($0) < 0.967 })
    b = max(b, out.map { abs($0) }.max()!)
  }
  precondition(a > 0.96 && b > 0.96)
  print("8ch coherent stress before/after EQ peak", a, b)
}
