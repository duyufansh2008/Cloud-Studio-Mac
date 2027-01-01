import SwiftUI

struct TouchCard: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduced
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.76 : 1)
      .scaleEffect(configuration.isPressed && !reduced ? 0.984 : 1)
      .animation(reduced ? nil : .easeOut(duration: 0.13), value: configuration.isPressed)
  }
}
struct SoundArt: View {
  var tint: Color
  var variant: Int
  var body: some View {
    Canvas { context, size in
      let n = 41
      let dx = size.width / CGFloat(n)
      for i in 0..<n {
        let x = Double(i) / Double(n - 1)
        let envelope = pow(sin(x * Double.pi), 0.72)
        let wave = cos(x * (14 + Double(variant) * 3) + Double(variant) * 1.9) * 0.26
        let height = size.height * (0.065 + envelope * (0.51 + wave + sin(x * 44.5) * 0.15))
        let rect = CGRect(
          x: CGFloat(i) * dx, y: (size.height - height) / 2, width: dx * 0.60, height: height)
        context.fill(
          Path(roundedRect: rect, cornerRadius: dx * 0.31),
          with: .color(tint.opacity(0.43 + 0.52 * envelope)))
      }
    }.accessibilityHidden(true)
  }
}

struct Welcome: View {
  let s: Session
  @AppStorage("finish") private var finish = "Red"
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var choice = 0
  @State private var entered = false
  private let modes = [
    ("music.note", "日常听歌", "保留音乐原来的声音", coral),
    ("gamecontroller.fill", "打游戏", "听清脚步来自哪边", mint),
    ("play.rectangle.fill", "看视频", "让环境声围绕在身边", Color(red: 0.48, green: 0.73, blue: 1)),
    ("mic.fill", "聊天变声", "先听听自己的新声音", Color(red: 0.79, green: 0.63, blue: 1)),
  ]
  private var ready: Bool { s.output != nil && s.hid?.link == 2 }
  private var title: String {
    if !ready { return "稍后连接" }
    if choice == 1 && s.game.running { return "继续使用 7.1" }
    if choice == 1 && s.game.card == nil { return "查看安装方法" }
    return ["用耳机听歌", "开启游戏环绕", "开启视频环绕", "用耳机试听"][choice]
  }
  private var tip: String {
    if !ready { return "插上无线接收器，打开耳机，切到 2.4 GHz。连上后这里会自动更新。" }
    if choice == 1 && s.game.running { return "7.1 已开启。听普通歌曲想要更宽的声音，可以在听音模式里打开「给立体声加环绕」。" }
    if choice == 1 && s.game.card == nil { return "游戏环绕需要随附的 7.1 声卡，安装后就可以使用。" }
    if choice == 1 && s.game.manualRouting { return "保持当前 Mac 输出。请在游戏里选择 Cloud Studio 7.1。" }
    return [
      "用耳机听原声，保留播放器自己的音效。",
      "暂时将 Mac 输出切到 Cloud Studio 7.1，停止时切回耳机。游戏里选 7.1 扬声器。系统询问麦克风权限时，请允许读取声卡。",
      "将 Mac 输出设为耳机，给视频加上环绕感。请允许系统音频录制，声音只在本机处理，不会保存。",
      "打开耳机麦克风，把声音只放给你听。选好声线后，再决定要不要送到通话里。",
    ][choice]
  }
  private func finishSetup(_ apply: Bool) {

    if apply && choice == 1 && s.game.running {
      UserDefaults.standard.set(true, forKey: "completedIntro15")
      s.page = 4
      s.intro = false
      return
    }
    UserDefaults.standard.set(true, forKey: "completedIntro15")
    s.intro = false
    guard apply && ready else { return }
    s.message = ""
    switch choice {
    case 1:
      s.page = 4
      s.listen(.game)
    case 2:
      s.page = 4
      s.listen(.space)
    case 3:
      s.page = 2
      s.stopMic()
      s.virtualMode = false
      if !s.change.enabled || (s.change.neural != nil && !s.bankReady) {
        s.change = s.bankReady ? VoiceChange(enabled: true, persona: 0) : VoiceChange(enabled: true)
      }
      s.startMic()
    default:
      s.page = 4
      s.listen(.music)
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Label("Cloud Studio", systemImage: "waveform").font(
          .system(size: 18, weight: .bold, design: .rounded))
        Spacer()
        if ready {
          Button("保留现有设置") { finishSetup(false) }.buttonStyle(.plain).foregroundStyle(subtle)
            .keyboardShortcut(.cancelAction)
        }
      }
      Spacer(minLength: 12)
      ZStack(alignment: .leading) {
        HStack(spacing: 8) {
          VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 8) {
              Circle().fill(ready ? mint : .orange).frame(width: 7, height: 7)
              Text(ready ? "Cloud III S Wireless   ·   " + s.battery : s.link).font(
                .callout.weight(.medium))
            }.foregroundStyle(ready ? mint : .orange)
            Text("先选你最常做的事").font(.system(size: 36, weight: .bold))
            Text("我们会帮你调好声音。以后随时都能切换。").font(.system(size: 15)).foregroundStyle(subtle)
          }.padding(.leading, 34)
          Spacer()
          ZStack {
            ForEach(0..<3, id: \.self) { j in
              Ellipse().stroke(modes[choice].3.opacity(0.26 - Double(j) * 0.06), lineWidth: 1.1)
                .frame(width: 240 + CGFloat(j) * 68, height: 150 + CGFloat(j) * 54).rotationEffect(
                  .degrees(-28))
            }
            if let device = NSImage(named: finish) {
              Image(nsImage: device).resizable().scaledToFit().frame(width: 270, height: 214)
                .shadow(color: .black.opacity(0.36), radius: 16, y: 13)
                .rotationEffect(.degrees(reduced || entered ? 0 : -6))
                .offset(y: reduced || entered ? 0 : 6)
            } else {
              HeadsetIllustration(finish: finish)
            }
          }.frame(width: 355, height: 245).padding(.trailing, 24)
        }
      }.frame(maxWidth: .infinity).background(
        RadialGradient(
          colors: [modes[choice].3.opacity(0.32), surface], center: UnitPoint(x: 0.78, y: 0.5),
          startRadius: 10, endRadius: 410)
      ).clipShape(RoundedRectangle(cornerRadius: 26))
      Spacer(minLength: 14)
      HStack(spacing: 14) {
        ForEach(modes.indices, id: \.self) { i in
          let m = modes[i]
          let on = choice == i
          Button {
            choice = i
          } label: {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Image(systemName: m.0).font(.system(size: 22, weight: .semibold)).foregroundStyle(
                  m.3
                ).frame(height: 27)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(
                  on ? m.3 : .white.opacity(0.22)
                ).font(.title3)
              }.padding(.bottom, 5)
              Text(m.1).font(.system(size: 17, weight: .semibold))
              Text(m.2).font(.callout).foregroundStyle(subtle)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(19)
              .background(on ? m.3.opacity(0.115) : surface, in: RoundedRectangle(cornerRadius: 18))
              .overlay(
                RoundedRectangle(cornerRadius: 18).stroke(
                  on ? m.3 : .white.opacity(0.055), lineWidth: 1.4)
              )
              .contentShape(Rectangle())
          }.buttonStyle(TouchCard()).accessibilityAddTraits(on ? .isSelected : [])
        }
      }
      Spacer(minLength: 14)
      HStack(spacing: 24) {
        HStack(alignment: .top, spacing: 10) {
          Image(systemName: ready ? "checkmark.circle" : "cable.connector").font(.title3)
            .foregroundStyle(ready ? modes[choice].3 : .orange)
          Text(tip).foregroundStyle(.white.opacity(0.8)).font(.system(size: 14)).lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
        }.id(choice).transition(.opacity)
        Spacer(minLength: 8)
        Button {
          finishSetup(true)
        } label: {
          HStack(spacing: 14) {
            Text(title)
            Image(systemName: "arrow.right")
          }.font(.system(size: 15, weight: .semibold)).padding(.horizontal, 24).frame(height: 48)
            .foregroundStyle(.white).background(
              Color(red: 0.86, green: 0.18, blue: 0.25), in: Capsule())
        }.buttonStyle(TouchCard()).disabled(ready && choice == 3 && s.input == nil)
      }.frame(height: 82)
    }.padding(.horizontal, 46).padding(.vertical, 32).frame(maxWidth: 1120, maxHeight: 795)
      .animation(reduced ? nil : .easeInOut(duration: 0.22), value: choice)
      .onAppear {
        if s.game.running || CommandLine.arguments.contains("--resume-game") { choice = 1 }
        withAnimation(reduced ? nil : .easeOut(duration: 0.42)) { entered = true }
      }
  }
}
