import SwiftUI
import SystemAudioTap

enum ListeningMode: Int, CaseIterable {
  case music, space, game
  var title: String { ["音乐原声", "影音空间", "游戏 7.1"][rawValue] }
  var symbol: String { ["music.note", "play.rectangle.fill", "gamecontroller.fill"][rawValue] }
  var caption: String { ["保留原来的声音", "让声音围绕在身边", "听清脚步方向"][rawValue] }
  var ink: Color { [coral, Color(red: 0.49, green: 0.73, blue: 1), mint][rawValue] }
}

extension Session {
  var listening: ListeningMode {
    if game.running || game.requesting { return .game }
    if active && curve.stage.enabled { return .space }
    return .music
  }
  @discardableResult func returnToHeadset() -> Bool {
    guard output != nil else {
      message = "请先插上耳机的无线接收器。"
      return false
    }
    stopAudio()
    refresh()
    if !outDefault { choose(false) }
    guard outDefault else {
      message = "请在 Mac 的声音设置里选择 HyperX 耳机。"
      return false
    }
    return true
  }
  @discardableResult func listen(_ choice: ListeningMode) -> Bool {
    message = ""
    game.note = ""
    if choice == .game {
      if game.running || game.requesting { return true }
      guard game.card != nil else {
        message = "请从安装包中打开「安装 7.1 声卡」，安装后按 ⌘R 刷新。"
        return false
      }
      guard output != nil, hid?.link == 2 else {
        message = "请打开耳机，并插上无线接收器。"
        return false
      }
      if !outDefault && !game.virtualIsDefault {
        choose(false)
        if !outDefault { return false }
      }
      if cinema.loading { cinema.stop() }
      game.useDefault = true
      game.request(self)
      return true
    }
    if cinema.playing || cinema.loading { cinema.stop() }
    guard returnToHeadset() else { return false }
    if choice == .space {
      let old = curve
      let oldName = selected
      if !curve.stage.enabled {
        var stage = curve.stage
        stage.enabled = true
        if stage.matrix == nil { stage.matrix = 12 }
        curve.stage = stage
      }
      startAudio()
      if !active {
        curve = old
        selected = oldName
        return false
      }
    }
    return true
  }
  func playMovie(start: Double = 0) {
    guard cinema.chosen != nil, returnToHeadset(), let target = output?.id else { return }
    cinema.play(target, start: start)
  }
  func openMusic() {
    if output != nil && !listen(.music) { return }
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music")
    else {
      message = "在 Mac 上没有找到「音乐」。"
      return
    }
    NSWorkspace.shared.openApplication(at: url, configuration: .init(), completionHandler: nil)
  }
}

struct ListeningView: View {
  @Bindable var s: Session
  @Environment(\.accessibilityReduceMotion) private var reduced
  @State private var advanced = false
  @State private var about = false
  var mode: ListeningMode { s.listening }
  var movie: Bool { s.cinema.playing }
  private var bus: GameBus { s.game }
  private var tone: Color { movie ? .orange : mode.ink }
  private var headline: String {
    if movie { return s.cinema.paused ? "音轨已暂停" : "本地音轨" }
    if bus.requesting { return "正在开启 7.1…" }
    if bus.running {
      if bus.testing { return "正在试听各个方向" }
      if !bus.routed { return "仅指定游戏使用 7.1" }
      switch bus.inputKind {
      case 1: return "7.1 已开 · 收到左右两路"
      case 2: return "立体声环绕播放中"
      case 3: return "多声道环绕播放中"
      default: return "7.1 已开 · 等待播放"
      }
    }
    if s.output == nil { return "等待连接耳机" }
    if !s.outDefault { return "正在使用其他输出" }
    if mode == .space { return "空间音效已开启" }
    return s.active ? "正在使用我的调音" : "保留音乐原声"
  }
  private var tip: String {
    if movie { return "本地文件只播放声音。选择上方任意模式可退出播放器。" }
    if bus.requesting { return "请允许读取虚拟声卡。不会因此打开耳机麦克风。" }
    if bus.running {
      if !bus.routed { return "在游戏里把声音输出选成 Cloud Studio 7.1。" }
      if bus.inputKind == 3 { return "正在按原有方向播放。下方的开关只影响左右两路的声音。" }
      if bus.showField { return "播放器送来左右两路。图中是模拟的位置，游戏送来多声道时会自动切换。" }
      if bus.inputKind == 1 { return "想让普通歌曲更有包围感？打开下方开关即可。" }
      return "打开游戏后选 7.1 扬声器。关掉游戏自带的耳机环绕，脚步方向会更清楚。"
    }
    if s.output == nil { return "接好无线接收器，再打开耳机。" }
    if !s.outDefault { return "点击上方任意模式，切换到 HyperX 耳机。" }
    if mode == .space { return "适合电影、演唱会和普通视频。拖动滑块，听听哪种距离感最舒服。" }
    return "听 Apple Music 的杜比全景声时，选原声即可。想要更宽的声音，试试「影音空间」。"
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      HStack(spacing: 12) {
        ForEach(ListeningMode.allCases, id: \.rawValue) { choice in
          let chosen = mode == choice && !movie && (choice != .music || s.outDefault)
          Button {
            if chosen && choice != .music { return }
            advanced = false
            s.listen(choice)
          } label: {
            VStack(alignment: .leading, spacing: 8) {
              HStack(spacing: 10) {
                Image(systemName: choice.symbol).font(.system(size: 18, weight: .semibold))
                  .foregroundStyle(choice.ink).frame(width: 23)
                Text(choice.title).font(.system(size: 16, weight: .semibold))
                Spacer()
                if chosen {
                  Image(systemName: "checkmark.circle.fill").foregroundStyle(choice.ink).font(
                    .title3)
                }
              }
              Text(choice.caption).font(.callout).foregroundStyle(subtle)
            }.padding(17).frame(maxWidth: .infinity, alignment: .leading)
              .background(
                chosen ? choice.ink.opacity(0.13) : surface, in: RoundedRectangle(cornerRadius: 16)
              )
              .overlay(
                RoundedRectangle(cornerRadius: 16).stroke(
                  chosen ? choice.ink : .white.opacity(0.07), lineWidth: 1.4)
              ).contentShape(Rectangle())
          }.buttonStyle(TouchCard()).accessibilityAddTraits(chosen ? .isSelected : [])
        }
      }.animation(reduced ? nil : .easeOut(duration: 0.18), value: mode)
      if !bus.note.isEmpty && s.message.isEmpty {
        Text(bus.note).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 20) {
        ZStack {
          if bus.running {
            GameView(s: s, reveal: { advanced = true }, bus: bus).field.frame(
              width: 270, height: 250
            ).scaleEffect(0.82)
          } else {
            ForEach(0..<3, id: \.self) { j in
              Circle().stroke(tone.opacity(0.24 - Double(j) * 0.05), lineWidth: 1.15).frame(
                width: 98 + CGFloat(j) * 44)
            }
            if mode == .space || movie {
              let layout = movie ? (s.cinema.chosen?.channels ?? 2) : s.curve.stage.layout
              SpeakerField(layout: layout, angle: 0, radius: 70, center: CGPoint(x: 115, y: 106))
            } else {
              SoundArt(tint: tone, variant: 2).frame(width: 196, height: 64)
            }
            Image(systemName: "headphones").font(.system(size: 30, weight: .medium)).frame(
              width: 66, height: 66
            ).background(surface, in: Circle()).overlay(Circle().stroke(tone.opacity(0.42)))
          }
        }.frame(width: 230, height: 212)
        VStack(alignment: .leading, spacing: 12) {
          HStack(spacing: 8) {
            Circle().fill(s.output == nil ? .orange : tone).frame(width: 7, height: 7)
            Text(headline).font(.system(size: 19, weight: .semibold)).lineLimit(1)
              .minimumScaleFactor(0.8)
            Spacer()
          }
          SmallText(tip)
          if bus.running {
            HStack {
              Toggle(
                "给立体声加环绕", isOn: Binding(get: { bus.expandStereo }, set: { bus.expandStereo = $0 })
              ).toggleStyle(.switch).disabled(bus.testing)
              Spacer()
              Button(bus.testing ? "停止试听" : "试听方向") { bus.test(GameLane.order) }
            }
          } else if bus.requesting {
            Button("取消") {
              bus.stop()
              s.refresh()
            }
          } else if mode == .space {
            HStack {
              Text("环绕感").foregroundStyle(subtle)
              Slider(
                value: Binding(
                  get: { s.curve.stage.strength ?? 1 }, set: { s.curve.stage.strength = $0 }),
                in: 0...1
              )
              .accessibilityLabel("环绕感")
            }
          } else if !movie {
            Button("如何听杜比全景声？") { about.toggle() }.buttonStyle(.plain).foregroundStyle(tone)
              .popover(isPresented: $about) {
                VStack(alignment: .leading, spacing: 10) {
                  Text("Apple Music").font(.headline)
                  Text("在「音乐」的设置里打开「播放」，把「杜比全景声」改为「始终打开」。选择支持的曲目，查看播放栏的杜比标志。").fixedSize(
                    horizontal: false, vertical: true)
                  Link(
                    "查看 Apple 说明",
                    destination: URL(string: "https://support.apple.com/zh-cn/109354")!)
                }.padding(18).frame(width: 312)
              }
          }
          Divider()
          HStack(spacing: 9) {
            Button {
              s.muted(false, s.outMute != true)
            } label: {
              Image(systemName: s.outMute == true ? "speaker.slash.fill" : "speaker.wave.2.fill")
            }.disabled(s.outMute == nil).help(s.outMute == true ? "取消静音" : "静音")
            Text(bus.linked ? "同步音量" : "耳机音量").font(.callout)
            Slider(value: Binding(get: { s.volume }, set: { s.adjust($0) }), in: 0...1).disabled(
              !s.canPlay
            ).accessibilityLabel("耳机音量")
            Text(s.canPlay ? "\(Int((s.volume*100).rounded()))%" : "—").monospacedDigit().frame(
              width: 42, alignment: .trailing)
          }
        }.padding(.trailing, 10)
      }.padding(.horizontal, 16).padding(.vertical, 13).frame(maxWidth: .infinity).background(
        LinearGradient(
          colors: [tone.opacity(0.11), surface], startPoint: .leading, endPoint: .trailing),
        in: RoundedRectangle(cornerRadius: 20))
      HStack(spacing: 12) {
        source("music.note", "Apple Music", s.output == nil ? "使用当前输出打开「音乐」" : "切到原声并打开「音乐」", coral)
        { s.openMusic() }
        source("film", "打开本地文件", "可听 DTS 和杜比电影原声", .orange) { s.cinema.select() }
      }
      if s.cinema.file != nil { CinemaView(s: s, player: s.cinema) }
      DisclosureGroup("更多设置", isExpanded: $advanced) {
        VStack(alignment: .leading, spacing: 14) {
          if bus.running {
            GameView(s: s, bus: bus)
          } else if mode == .space {
            SpatialView(s: s)
          } else if !movie {
            Toggle(
              "让「音乐」保留自己的音效",
              isOn: Binding(
                get: { s.directNames["com.apple.Music"] != nil },
                set: { s.chooseDirect("com.apple.Music", name: $0 ? "音乐" : nil) })
            ).toggleStyle(.switch)
            Toggle("游戏优先减少延迟", isOn: Binding(get: { bus.lowDelay }, set: { bus.lowDelay = $0 }))
              .toggleStyle(.switch)
            Button("仅在游戏里手动选择 7.1 声卡") {
              bus.useDefault = false
              bus.request(s)
            }.disabled(bus.card == nil || bus.requesting || s.output == nil || s.hid?.link != 2)
          } else {
            SmallText("先停止播放，再在音轨下调整对白和环境声。")
          }
        }.padding(.top, 14)
      }.padding(.horizontal, 12)
    }
  }
  func source(
    _ icon: String, _ name: String, _ caption: String, _ color: Color,
    _ action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: 13) {
        Image(systemName: icon).font(.system(size: 19, weight: .semibold)).foregroundStyle(color)
          .frame(width: 37, height: 37).background(
            color.opacity(0.115), in: RoundedRectangle(cornerRadius: 11))
        VStack(alignment: .leading, spacing: 5) {
          Text(name).font(.headline)
          Text(caption).font(.caption).foregroundStyle(subtle)
        }
        Spacer()
        Image(systemName: "chevron.right").font(.callout).foregroundStyle(subtle)
      }.padding(16).background(surface, in: RoundedRectangle(cornerRadius: 16)).contentShape(
        Rectangle())
    }.buttonStyle(TouchCard())
  }
}
