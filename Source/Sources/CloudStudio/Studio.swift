import HX
import SwiftUI
import SystemAudioTap

let coral = Color(red: 1, green: 0.31, blue: 0.33)
let mint = Color(red: 0.36, green: 0.89, blue: 0.71)
let subtle = Color.white.opacity(0.62)
let base = Color(red: 0.065, green: 0.067, blue: 0.083)
let surface = Color(red: 0.113, green: 0.117, blue: 0.142)
let pages = [
  ("我的耳机", "headphones"), ("声音偏好", "slider.vertical.3"), ("麦克风与变声", "mic.fill"),
  ("设置与帮助", "gearshape"), ("听音模式", "waveform.circle.fill"),
]
// Keep the 1.x keyboard shortcuts even though the common modes now come first.
let sidebarOrder = [0, 4, 1, 2, 3]
struct Panel<Content: View>: View {
  var title: String
  @ViewBuilder var content: Content
  init(_ title: String, @ViewBuilder _ block: () -> Content) {
    self.title = title
    self.content = block()
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      if !title.isEmpty { Text(title).font(.system(size: 15, weight: .semibold)) }
      content
    }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
      .background(surface, in: RoundedRectangle(cornerRadius: 18))
      .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.055)))
  }
}
struct SmallText: View {
  var text: String
  init(_ t: String) { text = t }
  var body: some View {
    Text(text).font(.system(size: 12)).lineSpacing(4).foregroundStyle(subtle).fixedSize(
      horizontal: false, vertical: true)
  }
}
struct Pair: View {
  let name: String
  let value: String
  init(_ a: String, _ b: String) {
    name = a
    value = b
  }
  var body: some View {
    HStack {
      Text(name).foregroundStyle(subtle)
      Spacer()
      Text(value).monospacedDigit().textSelection(.enabled)
    }
  }
}
struct Meter: View {
  @Environment(\.accessibilityReduceMotion) private var reduced
  var level: Double
  var body: some View {
    let fraction = min(1, max(0, (20 * log10(max(level, 0.00001)) + 60) / 60))
    GeometryReader { g in
      Capsule().fill(.white.opacity(0.08)).overlay(alignment: .leading) {
        Capsule().fill(
          LinearGradient(
            colors: [mint, mint, .yellow, coral], startPoint: .leading, endPoint: .trailing)
        ).frame(width: g.size.width).mask(alignment: .leading) {
          Rectangle().frame(width: g.size.width * fraction)
        }
      }
    }.frame(height: 6).animation(reduced ? nil : .linear(duration: 0.084), value: fraction)
  }
}
struct Volume: View {
  let s: Session
  var mic = false
  var body: some View {
    let value = mic ? s.gain : s.volume
    let muted = mic ? s.inMute : s.outMute
    let available = mic ? s.canRecord : s.canPlay
    let current = mic ? s.inDefault : s.outDefault
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Image(systemName: mic ? "mic.fill" : "speaker.wave.2.fill").foregroundStyle(coral)
        Text(mic ? "麦克风音量" : "耳机音量").font(.headline)
        Spacer()
        if !mic && s.game.linked {
          Label("音量已同步", systemImage: "link").font(.caption).foregroundStyle(mint)
        } else if current {
          Text(mic ? "默认输入" : "默认输出").font(.caption).foregroundStyle(mint)
        } else if s.port(mic) != nil && (mic || !s.game.routed) {
          Button(mic ? "设为输入" : "设为输出") { s.choose(mic) }.controlSize(.small)
        }
      }
      HStack {
        Button {
          s.muted(mic, muted != true)
        } label: {
          Image(
            systemName: mic
              ? (muted == true ? "mic.slash.fill" : "mic.fill")
              : (muted == true ? "speaker.slash.fill" : "speaker.wave.2.fill")
          ).frame(width: 18).foregroundStyle(muted == true ? coral : .white)
        }.disabled(muted == nil).help(muted == true ? "取消静音" : "静音")
        Slider(
          value: Binding(get: { mic ? s.gain : s.volume }, set: { s.adjust($0, mic) }), in: 0...1
        ).disabled(!available).accessibilityLabel(mic ? "输入音量" : "输出音量")
        Text(available ? "\(Int((value*100).rounded()))%" : "—").monospacedDigit().frame(
          width: 44, alignment: .trailing)
      }
    }
  }
}
struct MainView: View {
  @Bindable var s: Session
  @AppStorage("finish") var finish = "Red"
  @State var audioPermission = false
  @State private var loaded: Set<Int> = []

  @Environment(\.accessibilityReduceMotion) private var reduced
  @Namespace private var selection
  private var move: Animation? {
    reduced || CommandLine.arguments.contains("--check") ? nil : .easeOut(duration: 0.21)
  }
  private var hint: String {
    switch s.page {
    case 1:
      if s.game.running { return s.game.withEQ ? "调整后，可在游戏中直接听到变化。" : "打开「使用我的调音」让游戏也用上这套声音。" }
      if s.output == nil { return "可以先调好声音，连接耳机后再试听。" }
      if s.cinema.playing { return "停止音轨播放后可以开启系统音效。" }
      if !s.outDefault { return "请先将 HyperX 设为 Mac 的声音输出。" }
      return s.active ? "拖动滑块就能听到变化。" : "打开系统音效，边听边调。"
    case 2: return "选好声音，先自己听一听。"
    case 4: return "选一种听法，声音会自动切换。"
    default: return ""
    }
  }
  var body: some View {
    ZStack {
      if !s.intro || !loaded.isEmpty {
        workspace.opacity(s.intro ? 0 : 1).allowsHitTesting(!s.intro).accessibilityHidden(s.intro)
      }
      if s.intro { Welcome(s: s).background(base).transition(.opacity) }
    }.frame(minWidth: 1000, maxWidth: .infinity, minHeight: 620, maxHeight: .infinity)
      .background(base).preferredColorScheme(.dark).tint(coral).animation(move, value: s.intro)
  }
  var workspace: some View {
    HStack(spacing: 0) {
      sidebar
      Divider()
      VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 14) {
          VStack(alignment: .leading, spacing: 4) {
            Text(pages[s.page].0).font(.system(size: 25, weight: .bold))
            if !hint.isEmpty { Text(hint).font(.callout).foregroundStyle(subtle).lineLimit(1) }
          }.id(s.page).transition(.opacity).animation(move, value: s.page)
          Spacer()
          if s.monitoring && s.page != 2 {
            Button(s.virtualMode ? "停止通话输出" : "停止试听") { s.stopMic() }.tint(.orange)
          }
          if s.page == 1 && s.game.running {
            Toggle("使用我的调音", isOn: Binding(get: { s.game.withEQ }, set: { s.game.withEQ = $0 }))
              .toggleStyle(.switch)
          } else if s.page == 1 && s.output != nil && !s.cinema.playing && !s.game.requesting {
            HStack(spacing: 9) {
              Text("系统音效").fontWeight(.medium)
              Toggle(
                "",
                isOn: Binding(
                  get: { s.active },
                  set: { yes in
                    if !yes {
                      s.stopAudio()
                    } else if !s.outDefault {
                      s.message = "请先在「我的耳机」中把耳机设为输出。"
                    } else {
                      audioPermission = true
                    }
                  })
              ).toggleStyle(.switch).labelsHidden().accessibilityLabel("系统音效")
            }
          }
        }.padding(.horizontal, 28).frame(height: 76)
        ZStack(alignment: .topLeading) {
          ForEach(pages.indices, id: \.self) { i in
            if s.page == i || loaded.contains(i) {
              ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                  if !s.message.isEmpty {
                    HStack {
                      Text(s.message).fixedSize(horizontal: false, vertical: true)
                      Spacer()
                      Button {
                        s.message = ""
                      } label: {
                        Image(systemName: "xmark.circle.fill")
                      }.buttonStyle(.plain)
                    }
                    .padding(12).background(
                      coral.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                  }
                  switch i {
                  case 1: Equalizer(s: s)
                  case 2: VoiceView(s: s)
                  case 3: SettingsView(s: s)
                  case 4: ListeningView(s: s)
                  default: overview
                  }
                }.padding(.horizontal, 28).padding(.bottom, 24)
              }
              .opacity(s.page == i ? 1 : 0)
              .allowsHitTesting(s.page == i)
              .accessibilityHidden(s.page != i)
              .transition(.opacity)
              .onAppear { loaded.insert(i) }
            }
          }
        }
      }
      .animation(move, value: s.page)
    }
    .dropDestination(for: URL.self) { urls, _ in s.acceptTrack(urls) }
    .alert("开启系统音效？", isPresented: $audioPermission) {
      Button("取消", role: .cancel) {}
      Button("开启") { s.startAudio() }
    } message: {
      Text(
        "请允许系统音频录制，才能调整其他应用的声音。音频只在 Mac 上处理，不会保存或上传。关闭开关就能恢复。"
          + ((s.history.first?.values.contains(where: { $0 != 0 }) == true)
            ? " 耳机里保存的调音会同时生效。" : ""))
    }
    .alert(item: $s.pending) { edit in
      let extra = edit.id == 95 ? "这会停止环绕和系统音效。耳机原来的调音无法取回。" : ""
      return Alert(
        title: Text(edit.label + "？"),
        message: Text(extra + "这项改动会发送给耳机，退出后仍可能生效。请听一听效果。"),
        primaryButton: .default(Text("发送")) { s.send(edit) }, secondaryButton: .cancel(Text("取消"))
      )
    }
  }
  var batteryIcon: String {
    let n = s.hid?.percent ?? -1
    if n < 0 { return "battery.0" }
    return "battery." + String(min(100, ((Int(n) + 12) / 25) * 25))
  }
  var sidebar: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 9) {
        Image(systemName: "waveform").font(.system(size: 18, weight: .bold)).frame(
          width: 32, height: 32
        ).background(coral.gradient, in: RoundedRectangle(cornerRadius: 10))
        Text("Cloud Studio").font(.system(size: 17, weight: .bold, design: .rounded))
      }.padding(.horizontal, 8).padding(.vertical, 24)
      Text("CLOUD  III  S").font(.system(size: 10, weight: .bold)).tracking(1.8).foregroundStyle(
        subtle
      ).padding(.leading, 12).padding(.bottom, 6)
      ForEach(sidebarOrder, id: \.self) { j in
        if j == 3 { Divider().padding(.vertical, 8) }
        Button {
          s.page = j
          s.message = ""
        } label: {
          HStack(spacing: 11) {
            Image(systemName: pages[j].1).frame(width: 22).foregroundStyle(
              s.page == j ? coral : .white.opacity(0.68))
            Text(pages[j].0).fontWeight(s.page == j ? .semibold : .regular)
            Spacer()
          }.frame(height: 40).padding(.horizontal, 10).background {
            if s.page == j {
              RoundedRectangle(cornerRadius: 11).fill(.white.opacity(0.09))
                .matchedGeometryEffect(id: "selection", in: selection)
            }
          }.contentShape(Rectangle())
        }.buttonStyle(.plain).keyboardShortcut(
          KeyEquivalent(Character("\(j+1)")), modifiers: .command)
      }
      .animation(move, value: s.page)
      Spacer()
      if s.game.running {
        Text(s.game.routed ? "7.1  ·  系统输出" : "7.1  ·  仅指定游戏").font(.caption).foregroundStyle(mint)
        Meter(level: max(s.game.levels[8], s.game.levels[9])).padding(.bottom, 10)
      } else if s.active {
        Text(s.latency > 0 ? "系统音效已开启" : "系统音效准备中").font(.caption)
          .foregroundStyle(mint)
        Meter(level: s.peak).padding(.bottom, 10)
      }
      if s.cinema.playing && s.page != 4 {
        Button(s.cinema.paused ? "继续播放" : "暂停播放") { s.cinema.pause() }.padding(.bottom, 8)
      }
      Divider().padding(.bottom, 10)
      HStack(spacing: 8) {
        Circle().fill(s.hid?.link == 2 ? mint : .orange).frame(width: 7, height: 7)
        Text(s.link).font(.callout)
        Spacer()
        if let percent = s.hid?.percent, percent >= 0 {
          Text(s.battery).monospacedDigit().foregroundStyle(subtle).font(.callout)
        }
      }
    }.padding(.horizontal, 16).padding(.bottom, 22).frame(width: 206).background(
      .white.opacity(0.025))
  }
  @ViewBuilder var overview: some View {
    ZStack(alignment: .leading) {
      RoundedRectangle(cornerRadius: 22).fill(
        LinearGradient(
          colors: [
            Color(red: 0.12, green: 0.115, blue: 0.14), Color(red: 0.22, green: 0.12, blue: 0.15),
          ], startPoint: .leading, endPoint: .trailing))
      HStack {
        VStack(alignment: .leading, spacing: 12) {
          Text("HYPERX").font(.system(size: 12, weight: .heavy)).tracking(2.3).foregroundStyle(
            coral)
          Text("Cloud III S Wireless").font(.system(size: 30, weight: .bold, design: .rounded))
          HStack(spacing: 12) {
            Label(
              s.hid?.source == 3 ? "USB 本体" : "2.4 GHz",
              systemImage: s.hid?.source == 3
                ? "cable.connector" : "antenna.radiowaves.left.and.right")
            if let percent = s.hid?.percent, percent >= 0 {
              Text("·")
              Label(s.battery, systemImage: batteryIcon).foregroundStyle(mint)
            } else {
              Text("·")
              Text(s.link)
            }
          }.font(.callout).foregroundStyle(subtle)
          if s.hid?.link == 2 && s.hid?.source != 3 {
            HStack(spacing: 8) {
              let mode =
                s.game.running
                ? "游戏 7.1"
                : s.active
                  ? (s.curve.stage.enabled ? "影音空间" : "我的调音") : s.outDefault ? "音乐原声" : "正在使用其他输出"
              Image(systemName: "waveform")
              Text(mode)
            }.font(.callout.weight(.medium)).foregroundStyle(mint).padding(.horizontal, 12).padding(
              .vertical, 7
            ).background(mint.opacity(0.09), in: Capsule())
          }
        }.padding(.leading, 28)
        Spacer()
        if let img = NSImage(named: finish) {
          Image(nsImage: img).resizable().scaledToFit().frame(width: 262, height: 208).shadow(
            color: .black.opacity(0.35), radius: 14, y: 13
          ).id(finish).transition(.opacity).padding(.trailing, 28)
        } else {
          HeadsetIllustration(finish: finish).id(finish).padding(.trailing, 22)
        }
      }
    }.frame(height: 231).animation(move, value: finish)
    if s.hid?.link != 2 || s.hid?.source == 3 {
      Panel("") {
        HStack(spacing: 16) {
          Image(systemName: "antenna.radiowaves.left.and.right").font(.title).foregroundStyle(coral)
            .frame(width: 48, height: 48).background(
              coral.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
          VStack(alignment: .leading, spacing: 6) {
            Text(s.output == nil ? "连接无线接收器" : "打开耳机").font(.headline)
            SmallText(
              s.output == nil
                ? "把接收器插入 Mac，打开耳机并切到 2.4 GHz。连上后这里会自动更新。" : "把耳机切换到 2.4 GHz，连接后就能调整音量和提示音。")
          }
        }
      }
    }
    if s.output != nil || s.input != nil {
      HStack(spacing: 16) {
        if s.output != nil { Panel("") { Volume(s: s) } }
        if s.input != nil { Panel("") { Volume(s: s, mic: true) } }
      }
    }
    if s.hid?.link == 2 && s.hid?.source != 3 { HeadsetOptions(s: s) }
    if s.hasChannels {
      DisclosureGroup("左右声道") {
        HStack(spacing: 20) {
          ForEach(1...2, id: \.self) { n in
            Text(n == 1 ? "左" : "右").foregroundStyle(subtle)
            Slider(
              value: Binding(get: { n == 1 ? s.left : s.right }, set: { s.adjust($0, false, n) }),
              in: 0...1
            ).disabled(!s.hasChannels)
            Text("\(Int(((n==1 ? s.left:s.right)*100).rounded()))%").monospacedDigit().frame(
              width: 40)
          }
          if abs(s.left - s.right) > 0.001 {
            Button("同步") {
              let v = min(s.left, s.right)
              s.adjust(v, false, s.left > s.right ? 1 : 2)
            }.help("将较响的声道调低至另一侧音量")
          }
        }.padding(.top, 10)
      }.padding(.horizontal, 8)
    }
  }
}
