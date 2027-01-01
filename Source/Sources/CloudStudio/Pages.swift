import HX
import SwiftUI

struct VoiceView: View {
  @State private var band = 4
  @State private var showBand = false
  @Bindable var s: Session
  var body: some View {
    ChangeView(s: s)
    if s.input != nil || s.hid?.link == 2 {
      Panel("麦克风") {
        HStack(spacing: 24) {
          if s.rate == 48000 || s.denoise { Toggle("减少杂音", isOn: $s.denoise) }
          Toggle("音量更稳", isOn: $s.compressor)
          if let monitor = s.hid?.monitor, monitor >= 0 {
            Toggle("听到自己", isOn: Binding(get: { monitor == 1 }, set: { s.pending = .monitor($0) }))
              .disabled(!s.ready || (s.monitoring && monitor != 1))
          }
        }.toggleStyle(.switch)
        if s.hid?.monitor == 1, let index = s.hid?.monitorIndex, index >= 0 {
          Stepper(
            String(format: "原声回放音量   %+d 档", index - 6),
            value: Binding(get: { Int(index) }, set: { s.pending = .level($0) }), in: 0...12
          ).disabled(!s.ready)
        }
        DisclosureGroup("麦克风调音") {
          VStack(alignment: .leading, spacing: 14) {
            Picker(
              "音色",
              selection: Binding(
                get: { s.micEQ ? s.micPreset : 0 },
                set: {
                  s.micPreset = $0
                  s.micEQ = true
                })
            ) {
              Text("原声").tag(0)
              Text("明亮").tag(1)
              Text("清晰").tag(2)
              Text("浑厚").tag(3)
              Text("自定义").tag(4)
            }.pickerStyle(.segmented)
            if s.micEQ && s.micPreset == 4 {
              ForEach(0..<5, id: \.self) { row in
                HStack(spacing: 16) {
                  ForEach([row, row + 5], id: \.self) { i in
                    Button("\(Int(s.micBands.hz[i])) Hz") {
                      band = i
                      showBand = true
                    }.buttonStyle(.plain).foregroundStyle(showBand && band == i ? coral : .white)
                      .frame(
                        width: 72, alignment: .leading
                      ).help("调整这段声音")
                    Slider(value: $s.micBands.gains[i], in: -8...8)
                    Text(String(format: "%+.1f", s.micBands.gains[i])).monospacedDigit().frame(
                      width: 40)
                  }
                }
              }
              HStack {
                Button("还原麦克风音色") {
                  s.micBands = Curve()
                  showBand = false
                }
              }
              if showBand { BandEditor(curve: $s.micBands, band: band) { showBand = false } }
            }
            HStack {
              Toggle("停顿时静音", isOn: $s.gate)
              Spacer()
              Toggle("防止爆音", isOn: $s.limiter)
              Spacer()
              Toggle("减弱风声", isOn: $s.highPass)
              Spacer()
              Toggle("人声增强", isOn: $s.presence)
              Spacer()
              Toggle("柔和齿音", isOn: $s.deesser)
            }.toggleStyle(.switch)
            if s.hid?.link == 2 && (s.hid?.monitor ?? -1) < 0 {
              Menu("原声回放") {
                Button("开启…") { s.pending = .monitor(true) }.disabled(s.monitoring)
                Button("关闭…") { s.pending = .monitor(false) }
              }.disabled(!s.ready).frame(width: 140)
            }
            if s.hid?.monitorIndex == -1 && s.hid?.monitor == 1 {
              Button("恢复原声回放音量…") { s.pending = .level(6) }.disabled(!s.ready)
            }
          }.padding(.top, 10)
        }
      }
    }
  }
}
struct HeadsetOptions: View {
  let s: Session
  var body: some View {
    Panel("") {
      let timeout = Int(s.hid?.minutes ?? -1)
      let prompt = s.hid?.prompt ?? -1
      HStack {
        Label("闲置后关机", systemImage: "timer")
        Spacer()
        Menu {
          ForEach([10, 20, 30, 0], id: \.self) { minutes in
            Button(minutes == 0 ? "永不" : "\(minutes) 分钟") { s.pending = .sleep(minutes) }
              .disabled(timeout == minutes)
          }
        } label: {
          Text(timeout < 0 ? "选择时间" : timeout == 0 ? "永不" : "\(timeout) 分钟")
        }
        .frame(width: 155).disabled(!s.ready)
      }
      Divider()
      HStack {
        Label("耳机提示", systemImage: "speaker.wave.2")
        Spacer()
        if prompt < 0, let last = s.sentPrompt {
          Text("上次选择 · " + last).font(.caption).foregroundStyle(subtle)
        }
        Menu {
          Button("语音") { s.pending = .prompt(true) }.disabled(prompt == 1)
          Button("提示音") { s.pending = .prompt(false) }.disabled(prompt == 0)
        } label: {
          Text(prompt < 0 ? "选择提示方式" : prompt == 1 ? "语音" : "提示音")
        }
        .frame(width: 155).disabled(!s.ready)
      }
    }
  }
}
struct SettingsView: View {
  @AppStorage("showBatteryMenu") var showBatteryMenu = true
  @Bindable var s: Session
  var body: some View {
    Panel("") {
      Toggle("在菜单栏显示电量", isOn: $showBatteryMenu).toggleStyle(.switch)
      Divider()
      DisclosureGroup("播放设置") {
        VStack(alignment: .leading, spacing: 14) {
          Toggle("系统音效优先减少延迟", isOn: $s.fastBuffer).toggleStyle(.switch).disabled(s.active)
            .onChange(of: s.fastBuffer) { _, v in
              UserDefaults.standard.set(v, forKey: "shortBuffer")
            }
          if s.game.card != nil {
            Toggle("游戏低延迟", isOn: Binding(get: { s.game.lowDelay }, set: { s.game.lowDelay = $0 }))
              .toggleStyle(.switch).disabled(s.game.running || s.game.requesting)
            Toggle(
              "只让指定游戏使用 7.1",
              isOn: Binding(get: { s.game.manualRouting }, set: { s.game.manualRouting = $0 })
            )
            .toggleStyle(.switch).disabled(s.game.running || s.game.requesting)
            if s.game.manualRouting { SmallText("开启游戏 7.1 后，在游戏里把输出选成 Cloud Studio 7.1。") }
          }
          if s.game.running || s.active { SmallText("需要更改灰色选项时，先切回音乐原声。") }
          Divider()
          HStack {
            Text("保留这些应用的原声").font(.headline)
            Spacer()
            Menu("添加应用") {
              let ids = s.availableApps.keys.filter { s.directNames[$0] == nil }.sorted {
                (s.availableApps[$0] ?? "") < (s.availableApps[$1] ?? "")
              }
              if ids.isEmpty { Text("请先在目标应用中播放声音") }
              ForEach(ids, id: \.self) { k in
                Button(s.availableApps[k] ?? k) { s.chooseDirect(k, name: s.availableApps[k]) }
              }
            }.frame(width: 135)
          }
          if s.directNames.isEmpty {
            SmallText("把通话应用或音乐加到这里，它们就会跳过 Mac 音效。耳机里保存的设置仍会生效。")
          }
          ForEach(s.directNames.keys.sorted(), id: \.self) { id in
            HStack {
              Text(s.directNames[id] ?? id)
              Spacer()
              Text(s.availableApps[id] == nil ? "未运行" : "保留原声").foregroundStyle(subtle)
              Button("移除") { s.chooseDirect(id, name: nil) }
            }
          }
          if s.directError { SmallText("应用列表未能更新，请关闭系统音效后重试。") }
        }.padding(.top, 10).onAppear { s.refreshApps() }
      }
    }
    Panel("设备状态") {
      Pair("无线连接", s.link)
      Pair("7.1 环绕", s.game.card == nil ? "需要安装 7.1 声卡" : "已就绪")
      Pair("通话变声", s.virtual == nil ? "需要 BlackHole 2ch" : "已就绪")
      if let h = s.hid, h.mic >= 0 { Pair("耳机麦克风", h.mic == 1 ? "已静音" : "已打开") }
    }
    Panel("常见问题") {
      DisclosureGroup("连接与播放") {
        VStack(alignment: .leading, spacing: 10) {
          SmallText("没有声音时，检查接收器和 2.4 GHz 连接，按 ⌘R 刷新。在「我的耳机」中把耳机设为输出。")
          SmallText("游戏中应先开 7.1 再启动游戏，并选择 7.1 扬声器。普通歌曲只有左右两路也很常见。")
          SmallText("按 ⌘ 和句号键停止软件音效和麦克风处理。要重做首次设置，请打开菜单栏的「帮助」。")
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
      }
      DisclosureGroup("变声与通话") {
        VStack(alignment: .leading, spacing: 10) {
          SmallText("在「麦克风与变声」选择「用于通话」，点「发送到通话」。聊天软件的麦克风要选 BlackHole 2ch。")
          SmallText("听到两重声音时，关掉「听到自己」和通话软件里的麦克风试听。")
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
      }
    }
    DisclosureGroup("设备详情") {
      VStack(spacing: 10) {
        Pair(
          "耳机输出", s.output == nil ? "未识别" : "\(s.output?.outputChannelCount ?? 0) 声道 · \(s.rate) Hz"
        )
        Pair("麦克风", s.input == nil ? "未识别" : "\(s.input?.inputChannelCount ?? 0) 声道")
        if let h = s.hid {
          if h.status == 0 && h.source != 3 {
            Pair("接收器", "03F0 / 02CC")
            Pair("版本", String(format: "0x%04X", h.rev))
          }
          if h.wired > 0 { Pair("耳机本体", String(format: "03F0 / 01CC  ·  0x%04X", h.wired)) }
          if h.source > 0 { Pair("电量来源", h.source == 3 ? "充电线" : "无线接收器") }
          if h.mv > 0 { Pair("电池电压", "\(h.mv) mV") }
          if h.monitorIndex >= 0 { Pair("原声回放", String(format: "%+d 档", h.monitorIndex - 6)) }
        }
        if s.active { Pair("已播放帧数", String(s.frames)) }
        Pair("上次检查", s.lastScan?.formatted(date: .omitted, time: .standard) ?? "—")
      }.padding(15)
    }
    SmallText("Cloud Studio 1.8  ·  独立开发的耳机工具，与 HyperX 无隶属关系。")
  }
}
