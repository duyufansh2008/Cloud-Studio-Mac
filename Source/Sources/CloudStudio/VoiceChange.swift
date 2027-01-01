import SwiftUI

struct VoiceChange: Codable, Equatable {
  var enabled = false, detail = false, fast = true
  var shift = 3.0, formant = 1.5, robot = 0.0
  var persona: Int?
  var tune: Double?
  var neural: Int? { enabled ? persona : nil }
  var valid: Bool {
    (persona.map { (0...3).contains($0) } ?? true) && (-4...4).contains(tune ?? 0)
      && (-12...12).contains(shift) && (-6...6).contains(formant) && (0...1).contains(robot)
  }
  static let presets: [(String, Double, Double, Double)] = [
    ("清亮", 3, 1.5, 0), ("低沉", -3, -1.5, 0), ("暖声", -1, -2, 0), ("精灵", 7, 3.5, 0),
    ("巨人", -7, -3.5, 0), ("机器人", -1, 0, 0.86),
  ]
}
struct ChangeView: View {
  @Bindable var s: Session
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var confirm = false
  @State private var custom = false
  private var v: VoiceChange { s.change }
  private let names = ["御姐", "萝莉", "正太", "青年"]
  private let lines = ["从容 · 偏低", "轻快 · 甜亮", "灵动 · 清脆", "自然 · 温暖"]
  private let inks: [Color] = [
    Color(red: 1, green: 0.56, blue: 0.42), Color(red: 1, green: 0.56, blue: 0.78),
    Color(red: 0.43, green: 0.77, blue: 1), mint,
  ]
  private var action: String {
    if s.asking { return "取消" }
    if s.monitoring { return s.virtualMode ? "结束通话输出" : "停止试听" }
    return s.virtualMode ? "发送到通话" : "开始试听"
  }
  private var destination: String {
    if s.asking { return "正在准备麦克风…" }
    if s.virtualMode { return "在游戏或聊天应用里，将麦克风选为 BlackHole 2ch。" }
    if s.virtual == nil { return "只有你能听见。安装 BlackHole 2ch 后可以在通话里用。" }
    return "只有你能听见。试着说「左边有人，我们一起走」。"
  }
  private func original() {
    var v = self.v
    v.enabled = false
    v.persona = nil
    s.selectVoice(v)
  }
  var body: some View {
    Panel("") {
      HStack(spacing: 10) {
        Text("选一种声线").font(.system(size: 17, weight: .semibold))
        Text("AI 变声").foregroundStyle(mint).font(.caption.weight(.semibold)).padding(.horizontal, 8)
          .padding(.vertical, 4).background(mint.opacity(0.10), in: Capsule())
        Spacer()
        Button {
          if v.enabled && s.virtualMode && (s.monitoring || s.asking) {
            confirm = true
          } else {
            original()
          }
        } label: {
          Label(v.enabled ? "切回原声" : "正在使用原声", systemImage: "mic.fill")
        }.disabled(!v.enabled)
      }
      HStack(spacing: 11) {
        ForEach(0..<4, id: \.self) { i in
          let active = v.neural == i
          let ink = inks[i]
          Button {
            var next = v
            next.persona = i
            next.enabled = true
            if next.neural != v.neural { next.tune = 0 }
            s.selectVoice(next)
          } label: {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text(names[i]).font(.system(size: 18, weight: .bold))
                Spacer()
                if active {
                  Image(systemName: "checkmark.circle.fill").foregroundStyle(ink).font(.title3)
                }
              }
              Text(lines[i]).font(.callout).foregroundStyle(.white.opacity(0.72))
              SoundArt(tint: ink, variant: i).frame(height: 39).padding(.top, 3)
            }.padding(15).frame(maxWidth: .infinity)
              .background(
                LinearGradient(
                  colors: [ink.opacity(active ? 0.24 : 0.115), ink.opacity(0.045)],
                  startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 15)
              )
              .overlay(
                RoundedRectangle(cornerRadius: 15).stroke(
                  ink.opacity(active ? 0.96 : 0.18), lineWidth: 1.4)
              ).contentShape(Rectangle())
          }.buttonStyle(TouchCard()).accessibilityAddTraits(active ? .isSelected : []).disabled(
            !s.bankReady)
        }
      }.animation(reduced ? nil : .easeOut(duration: 0.18), value: v.neural)
      if !LocalCharacter.available {
        SmallText("六种基础变声可以直接使用。上方四种 AI 声线需要先运行下载包中的「构建 AI 版.command」。")
      } else if !s.bankReady {
        HStack {
          SmallText("首次使用需下载声线包，约 42 MB。下载后离线可用。")
          Spacer()
          if let n = s.download {
            ProgressView(value: Double(n), total: 5).frame(width: 130)
          } else {
            Button("下载声线包") { s.getVoices() }.buttonStyle(.borderedProminent)
          }
        }
      }
      HStack(spacing: 8) {
        ForEach(VoiceChange.presets.indices, id: \.self) { i in
          let (name, p, f, r) = VoiceChange.presets[i]
          let active =
            v.enabled && v.neural == nil && p == v.shift && f == v.formant && r == v.robot
          Button {
            s.selectVoice(
              VoiceChange(
                enabled: true, detail: v.detail, fast: v.fast, shift: p, formant: f, robot: r))
          } label: {
            Text(name).font(.callout.weight(.medium)).frame(maxWidth: .infinity).padding(
              .vertical, 8
            )
            .foregroundStyle(active ? coral : .white.opacity(0.86))
            .background(
              (active ? coral : .white).opacity(active ? 0.18 : 0.065),
              in: RoundedRectangle(cornerRadius: 9))
          }.buttonStyle(TouchCard())
        }
      }
      Divider()
      HStack(spacing: 14) {
        Picker("谁能听见", selection: $s.virtualMode) {
          Text("自己试听").tag(false)
          Text("用于通话").tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 208).disabled(
          s.asking || s.monitoring || s.virtual == nil)
        if s.monitoring { Meter(level: s.micPeak) } else { Spacer() }
        Button {
          if s.asking || s.monitoring { s.stopMic() } else { s.startMic() }
        } label: {
          Label(action, systemImage: s.monitoring || s.asking ? "stop.fill" : "play.fill").frame(
            minWidth: 95)
        }.buttonStyle(.borderedProminent).controlSize(.large).disabled(
          !s.asking && !s.monitoring
            && (s.input == nil || (s.virtualMode ? s.virtual == nil : s.output == nil)
              || (v.neural != nil && !s.bankReady))
        )
      }
      SmallText(destination)
      if s.hid?.mic == 1 { SmallText("耳机麦克风已静音，按一下耳机上的麦克风键再说话。") }
      if s.inMute == true {
        HStack {
          Text("麦克风已静音").foregroundStyle(.orange)
          Spacer()
          Button("取消静音") { s.muted(true, false) }
        }
      }
      if s.hid?.monitor == 1 && !s.virtualMode {
        HStack {
          SmallText("耳机正在回放原声。关掉它，试听时就不会听见两重声音。")
          Spacer()
          Button("关闭回放…") { s.pending = .monitor(false) }.disabled(!s.ready)
        }
      }
      DisclosureGroup("调整声线和试听音量", isExpanded: $custom) {
        VStack(spacing: 12) {
          if v.neural != nil {
            row("声音高低", Binding(get: { v.tune ?? 0 }, set: { s.change.tune = $0 }), -4...4, 0.5)
            SmallText("如果咬字不够清楚，试着调低一些，或换成「青年」。")
          } else if v.enabled {
            row("声音高低", $s.change.shift, -12...12, 0.5)
            row("浑厚到清亮", $s.change.formant, -6...6, 0.5)
            row("机械感", $s.change.robot, 0...1, 0.01)
            Picker("偏好", selection: $s.change.detail) {
              Text("跟得更快").tag(false)
              Text("声音更细腻").tag(true)
            }.pickerStyle(.segmented).disabled(s.monitoring || s.asking)
          }
          if !s.virtualMode { row("试听音量", $s.listenLevel, -36...(-6), 1) }
          Toggle("优先减少延迟", isOn: $s.change.fast).disabled(s.monitoring || s.asking).toggleStyle(
            .switch)
        }.padding(.top, 10)
      }.foregroundStyle(.white.opacity(0.85))
      HStack {
        Text("声音只在这台 Mac 上处理。AI 声线供个人非商业体验。").font(.caption).foregroundStyle(subtle)
        Spacer()
        Link(
          "使用说明",
          destination: URL(
            string: "https://sites.google.com/site/shinnosuketakamichi/research-topics/jvs_corpus")!
        ).font(.caption)
      }
    }.alert("让对方听到你的原声？", isPresented: $confirm) {
      Button("取消", role: .cancel) {}
      Button("切回原声") { original() }
    }
  }
  func row(_ name: String, _ x: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double)
    -> some View
  {
    HStack {
      Text(name).frame(width: 76, alignment: .leading)
      Slider(value: x, in: range, step: step).accessibilityLabel(name)
      Text(
        step == 0.01 || step == 1
          ? String(
            format: "%.0f%%",
            100 * (x.wrappedValue - range.lowerBound) / (range.upperBound - range.lowerBound))
          : String(format: "%+.1f", x.wrappedValue)
      ).monospacedDigit().frame(width: 56, alignment: .trailing)
    }
  }
}
