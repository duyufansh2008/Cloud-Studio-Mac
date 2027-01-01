import AVFoundation
import HX
import SwiftUI

struct Soundtrack: Identifiable {
  let id: Int
  let codec: String
  let profile: String
  let source: Int
  let channels: Int
  let language: String
  var name: String {
    let labels = [
      "ac3": "Dolby Digital", "eac3": "Dolby Digital Plus", "truehd": "Dolby TrueHD", "dts": "DTS",
    ]
    let brand = labels[codec] ?? codec.uppercased()
    return profile.isEmpty || profile == brand || profile == "unknown"
      ? brand : (profile.hasPrefix(brand) ? profile : brand + " · " + profile)
  }
  var layout: String {
    switch channels {
    case 6: return "5.1"
    case 8: return "7.1"
    case 12: return "7.1.4"
    default: return "2.0"
    }
  }
  var label: String {
    "\(id+1)   \(name)    ·    \(source) 声道"
      + (language.isEmpty ? "" : "    ·    " + language.uppercased())
  }
}
enum CinemaIssue: LocalizedError {
  case tool, track, decode, renderer
  var errorDescription: String? {
    switch self {
    case .tool: return "需要本机的 ffmpeg 和 ffprobe。安装 Homebrew 的 ffmpeg 后重新打开。"
    case .track: return "未识别到可用的本地音轨。请选择没有内容保护的音频或视频文件。"
    case .decode: return "音轨无法解码或读取中断，请尝试其他音轨。"
    case .renderer: return "无法启动 Apple 耳机空间渲染，请检查当前输出设备。"
    }
  }
}
struct CinemaMix {
  var center = 0.0, rear = 0.0, bass = -6.0
}
enum Decoder {
  static func tool(_ name: String) throws -> Process {
    let p = Process()
    for dir in ["/opt/homebrew/bin/", "/usr/local/bin/"]
    where FileManager.default.isExecutableFile(atPath: dir + name) {
      p.executableURL = URL(fileURLWithPath: dir + name)
      p.standardError = FileHandle.nullDevice
      p.standardInput = FileHandle.nullDevice
      return p
    }
    throw CinemaIssue.tool
  }
  static let limits = [
    "-v", "error", "-protocol_whitelist", "file,pipe", "-format_whitelist",
    "matroska,webm,mov,mp4,m4a,3gp,3g2,mj2,avi,mpegts,mpeg,wav,flac,mp3,ac3,eac3,dts,truehd,mlp,aac,aiff,caf,ogg",
  ]
  static func probe(_ url: URL) throws -> ([Soundtrack], Double) {
    guard url.isFileURL else { throw CinemaIssue.track }
    let p = try tool("ffprobe")
    let pipe = Pipe()
    p.arguments =
      limits + [
        "-select_streams", "a", "-show_entries",
        "stream=index,codec_name,channels,profile,channel_layout:stream_tags=language:format=duration",
        "-of", "json", url.path,
      ]
    p.standardOutput = pipe
    try p.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0,
      let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let items = obj["streams"] as? [[String: Any]]
    else { throw CinemaIssue.track }
    let tracks = items.compactMap { item -> Soundtrack? in
      guard let id = item["index"] as? Int, let n = item["channels"] as? Int, n > 0,
        let codec = item["codec_name"] as? String
      else { return nil }
      let lang = (item["tags"] as? [String: String])?["language"] ?? ""
      let layout = item["channel_layout"] as? String
      let count = layout == "7.1.4" ? 12 : n >= 8 ? 8 : n >= 5 ? 6 : 2
      return Soundtrack(
        id: id, codec: codec, profile: item["profile"] as? String ?? "", source: n, channels: count,
        language: lang)
    }
    guard !tracks.isEmpty else { throw CinemaIssue.track }
    let duration = Double((obj["format"] as? [String: Any])?["duration"] as? String ?? "") ?? 0
    return (tracks, duration.isFinite && duration > 0 && duration < 1e8 ? duration : 0)
  }
  // Decoder and renderer run on a worker. Only a small queue of PCM buffers
  // crosses to the player. Cancellation also terminates the child process.
  static func render(
    _ url: URL, _ track: Soundtrack, _ mix: CinemaMix, _ start: Double,
    opened: (Process) -> Void, consume: ([Float], Int32) throws -> Void
  ) throws {
    guard url.isFileURL else { throw CinemaIssue.track }
    let p = try tool("ffmpeg")
    let pipe = Pipe()
    var args = limits + ["-nostdin"]
    if start > 0 { args += ["-ss", String(start)] }
    let n = track.channels
    let layout = n == 6 ? "5.1(side)" : n == 2 ? "stereo" : track.layout
    args += [
      "-i", url.path, "-map", "0:\(track.id)", "-vn", "-sn", "-dn", "-ar", "48000",
      "-channel_layout", layout, "-c:a", "pcm_f32le", "-f", "f32le", "pipe:1",
    ]
    p.arguments = args
    p.standardOutput = pipe
    let stage = n > 2 ? stageChannels(48000, Int32(n)) : nil
    if n > 2 && stage == nil { throw CinemaIssue.renderer }
    defer { stageFree(stage) }
    stageLayout(stage, Int32(n), 0, 1.65, 0.035, mix.center, mix.rear, mix.bass)
    try p.run()
    opened(p)
    defer {
      try? pipe.fileHandleForReading.close()
      if p.isRunning { p.terminate() }
      p.waitUntilExit()
    }
    let stride = n * 4
    var pending = Data()
    var total = 0
    var eof = false
    while !eof {
      try Task.checkCancellation()
      if let chunk = try pipe.fileHandleForReading.read(upToCount: stride * 2048), !chunk.isEmpty {
        pending.append(chunk)
      } else {
        eof = true
      }
      while pending.count >= stride * 2048 || (eof && pending.count >= stride) {
        let frames = min(2048, pending.count / stride)
        var pcm = [Float](repeating: 0, count: frames * n)
        _ = pcm.withUnsafeMutableBytes { pending.copyBytes(to: $0, count: frames * stride) }
        pending.removeFirst(frames * stride)
        if let stage {
          var out = [Float](repeating: 0, count: frames * 2)
          guard stageDecode(stage, pcm, &out, Int32(frames)) == 1 else {
            throw CinemaIssue.renderer
          }
          try consume(out, stageAlgorithm(stage))
        } else {
          try consume(pcm.map { $0.isFinite ? max(-1, min(1, $0)) : 0 }, 0)
        }
        total += frames
      }
    }
    p.waitUntilExit()
    guard total > 0, p.terminationStatus == 0 else { throw CinemaIssue.decode }
  }
}
@MainActor @Observable final class Cinema {
  var file: URL?
  var tracks = [Soundtrack]()
  var selection = 0
  var chosen: Soundtrack? { tracks.first { $0.id == selection } }
  var duration = 0.0
  var position = 0.0
  var device: UInt32?
  var playing = false
  var paused = false
  var loading = false
  var status = "选择文件后可切换音轨"
  var mix = CinemaMix()
  var volume = 0.32 { didSet { node?.volume = Float(volume) } }
  private var token = UUID()
  private var task: Task<Void, Never>?
  private var child: Process?
  private var engine: AVAudioEngine?
  private var node: AVAudioPlayerNode?
  private var remaining = 0
  private var finished = false
  func select() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    panel.prompt = "读取音轨"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    load(url)
  }
  func load(_ url: URL) {
    stop()
    file = url
    tracks = []
    duration = 0
    loading = true
    status = "正在读取音轨…"
    let tag = token
    Task {
      let work = Task.detached { try Decoder.probe(url) }
      do {
        let (items, seconds) = try await work.value
        guard token == tag else { return }
        tracks = items
        duration = seconds
        selection = items[0].id
        status = "就绪"
      } catch { if token == tag { status = error.localizedDescription } }
      if token == tag { loading = false }
    }
  }
  func pause() {
    guard playing, let node else { return }
    if paused { node.play() } else { node.pause() }
    paused.toggle()
  }
  func stop() {
    token = UUID()
    task?.cancel()
    task = nil
    if child?.isRunning == true { child?.terminate() }
    child = nil
    node?.stop()
    engine?.stop()
    node = nil
    engine = nil
    device = nil
    remaining = 0
    paused = false
    playing = false
    finished = false
    loading = false
    position = 0
    status = tracks.isEmpty ? "选择文件后可切换音轨" : "就绪"
  }
  func play(_ target: UInt32, start: Double = 0) {
    guard let file, let track = chosen else { return }
    stop()
    let tag = token
    let eng = AVAudioEngine()
    let speaker = AVAudioPlayerNode()
    let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
    do {
      try eng.outputNode.auAudioUnit.setDeviceID(target)
      eng.attach(speaker)
      eng.connect(speaker, to: eng.mainMixerNode, format: format)
      speaker.volume = Float(volume)
      eng.prepare()
      try eng.start()
    } catch {
      status = "耳机输出暂不可用。" + error.localizedDescription
      return
    }
    engine = eng
    node = speaker
    device = target
    playing = true
    position = start
    status = "解码中…"
    speaker.play()
    let params = mix
    let slots = DispatchSemaphore(value: 7)
    task = Task.detached(priority: .userInitiated) { [weak self] in
      do {
        try Decoder.render(
          file, track, params, start,
          opened: { [weak self] process in
            Task { @MainActor in
              if self?.token == tag {
                self?.child = process
              } else if process.isRunning {
                process.terminate()
              }
            }
          },
          consume: { [weak self] samples, alg in
            while slots.wait(timeout: .now() + 0.1) == .timedOut { try Task.checkCancellation() }
            try Task.checkCancellation()
            Task { @MainActor in
              guard let self, self.token == tag, let node = self.node else {
                slots.signal()
                return
              }
              let frames = samples.count / 2
              let buf = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
              buf.frameLength = buf.frameCapacity
              for k in 0..<frames {
                buf.floatChannelData![0][k] = samples[2 * k]
                buf.floatChannelData![1][k] = samples[2 * k + 1]
              }
              self.remaining += 1
              self.status = alg == 6 || alg == 2 ? "正在播放环绕声" : "正在播放立体声"
              node.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                slots.signal()
                Task { @MainActor in
                  guard let self, self.token == tag else { return }
                  self.remaining -= 1
                  self.position += Double(frames) / 48000
                  if self.finished && self.remaining == 0 {
                    self.stop()
                    self.status = "已播放完毕"
                  }
                }
              }
            }
          })
        await MainActor.run { [weak self] in
          guard let self, self.token == tag else { return }
          self.finished = true
          if self.remaining == 0 {
            self.stop()
            self.status = "已播放完毕"
          }
        }
      } catch {
        await MainActor.run { [weak self] in
          if let self, self.token == tag {
            self.stop()
            self.status = error.localizedDescription
          }
        }
      }
    }
  }
}
