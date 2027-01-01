import HX
import SwiftUI

struct VoiceView: View {
  @State private var band = 4
  @State private var showBand = false
  @Bindable var s: Session
  var body: some View {
    ChangeView(s: s)
    Panel("") { Volume(s: s, mic: true) }
    Panel("把话说得更清楚") {
      Picker("音色", selection: $s.micPreset) {
        Text("原声").tag(0)
        Text("明亮").tag(1)
        Text("清晰").tag(2)
        Text("浑厚").tag(3)
        Text("自定义").tag(4)
      }.pickerStyle(.segmented)
      if s.micPreset == 4 {
        ForEach(0..<5, id: \.self) { row in
          HStack(spacing: 16) {
            ForEach([row, row + 5], id: \.self) { i in
              Button("\(Int(s.micBands.hz[i])) Hz") {
                band = i
                showBand = true
              }.buttonStyle(.plain).foregroundStyle(showBand && band == i ? coral : .white).frame(
                width: 72, alignment: .leading
              ).help("调整这段声音")
              Slider(value: $s.micBands.gains[i], in: -8...8)
              Text(String(format: "%+.1f", s.micBands.gains[i])).monospacedDigit().frame(width: 40)
            }
          }
        }
        HStack {
          Button("还原麦克风音色") {
            s.micBands = Curve()
            showBand = false
          }
          Spacer()
          Toggle("精细调整", isOn: $showBand).toggleStyle(.button)
        }
        if showBand { BandEditor(curve: $s.micBands, band: band) { showBand = false } }
      }
      HStack {
        Toggle("减少杂音", isOn: $s.denoise).disabled(s.rate != 48000).help(
          "适合键盘声、风扇声较大的环境")
        Spacer()
        Toggle("停顿时静音", isOn: $s.gate)
        Spacer()
        Toggle("音量更稳", isOn: $s.compressor)
        Spacer()
        Toggle("防止爆音", isOn: $s.limiter)
      }.toggleStyle(.switch)
      HStack {
        Toggle("应用音色", isOn: $s.micEQ)
        Spacer()
        Toggle("减弱风声", isOn: $s.highPass).help("减轻吹气的声音")
        Spacer()
        Toggle("人声增强", isOn: $s.presence).help("让人声更突出")
        Spacer()
        Toggle("柔和齿音", isOn: $s.deesser).help("让「丝」和「嘶」的声音不刺耳")
      }.toggleStyle(.switch)
      if s.denoise {
        SmallText(s.rate == 48000 ? "降噪可能让声音稍慢一点。" : "当前声音格式不支持降噪。")
      }
      SmallText("在嘈杂的地方试试降噪。说话忽大忽小时，打开「音量更稳」。")
    }
    Panel("在耳机里听见原声") {
      HStack {
        Text(s.hid?.monitor == 1 ? "已开启" : s.hid?.monitor == 0 ? "已关闭" : "暂时读不到状态").foregroundStyle(
          subtle)
        Spacer()
        Button("关闭…") { s.pending = .monitor(false) }.disabled(!s.ready)
        Button("开启…") { s.pending = .monitor(true) }.disabled(!s.ready || s.monitoring)
      }
      if let index = s.hid?.monitorIndex, index >= 0 {
        HStack {
          Text("原声音量").foregroundStyle(subtle)
          Spacer()
          Button("−") { s.pending = .level(Int(index) - 1) }.disabled(!s.ready || index == 0)
          Text(String(format: "%+d 档", index - 6)).monospacedDigit().frame(width: 56)
          Button("+") { s.pending = .level(Int(index) + 1) }.disabled(!s.ready || index == 12)
        }
      }
      if s.hid?.monitorIndex == -1 && s.hid?.link == 2 {
        HStack {
          SmallText("暂时读不到音量。")
          Spacer()
          Button("恢复默认音量…") { s.pending = .level(6) }.disabled(!s.ready)
        }
      }
      SmallText("耳机会直接播放你的原声。变声试听时建议关闭，避免听到两次。")
    }
  }
}
struct SettingsView: View {
  @AppStorage("showBatteryMenu") var showBatteryMenu = true
  @Bindable var s: Session
  @State var minutes = 30
  var body: some View {
    Panel("自动关机") {
      HStack {
        Picker("闲置时间", selection: $minutes) {
          ForEach([10, 20, 30, 0], id: \.self) { i in Text(i == 0 ? "永不" : "\(i) 分钟").tag(i) }
        }.pickerStyle(.segmented)
        Button("应用…") { s.pending = .sleep(minutes) }.disabled(!s.ready)
      }
      let current = s.hid?.minutes ?? -1
      Pair("耳机当前设置", current < 0 ? "暂时读不到" : current == 0 ? "永不" : "\(current) 分钟")
    }
    .onChange(of: s.hid?.minutes, initial: true) { _, now in
      if let now, [0, 10, 20, 30].contains(Int(now)) { minutes = Int(now) }
    }
    Panel("耳机提示") {
      HStack {
        Text("电量及状态播报").foregroundStyle(subtle)
        Spacer()
        Button("使用语音…") { s.pending = .prompt(true) }.disabled(!s.ready)
        Button("使用提示音…") { s.pending = .prompt(false) }.disabled(!s.ready)
      }
      Pair("耳机当前设置", s.hid?.prompt == 1 ? "语音" : s.hid?.prompt == 0 ? "提示音" : "暂时读不到")
      if let prompt = s.sentPrompt, (s.hid?.prompt ?? -1) < 0 { Pair("上次选择", prompt) }
      if (s.hid?.prompt ?? -1) < 0 { SmallText("短按一次耳机电源键，听听现在用的是哪种提示。") }
    }
    Panel("Mac 菜单栏") {
      Toggle("应用运行时显示耳机电量", isOn: $showBatteryMenu).toggleStyle(.switch)
    }
    Panel("声音设置会保存在哪里？") {
      Pair("Mac 音效", s.game.running ? "7.1 独立声道" : s.active ? "已开启" : "已关闭")
      SmallText("系统音效只在应用打开时生效。想换电脑也能用，请到「声音偏好」保存到耳机。两边都打开时，效果会叠加。")
      HStack {
        Button("声音偏好") { s.page = 1 }
        Button("连接与帮助") { s.page = 5 }
      }
    }
    Panel("哪些应用使用音效") {
      Toggle("优先减少延迟", isOn: $s.fastBuffer).toggleStyle(.switch).disabled(s.active)
        .onChange(of: s.fastBuffer) { _, v in UserDefaults.standard.set(v, forKey: "shortBuffer") }
      SmallText("适合游戏。请先关闭系统音效再切换。")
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
    }.onAppear { s.refreshApps() }
    if !s.lastWrite.isEmpty { SmallText(s.lastWrite) }
  }
}
struct InfoView: View {
  @Bindable var s: Session
  var body: some View {
    Panel("连接状态") {
      Pair("耳机", modelName)
      Pair("无线连接", s.link)
      Pair("剩余电量", s.battery)
      Pair("7.1 环绕", s.game.card == nil ? "需要安装 7.1 声卡" : "已就绪")
      Pair("通话变声", s.virtual == nil ? "需要 BlackHole 2ch" : "已就绪")
      if let h = s.hid, h.mic >= 0 { Pair("耳机麦克风", h.mic == 1 ? "已静音" : "已打开") }
      HStack {
        Button("重新检查") {
          s.refresh()
          s.poll()
        }.disabled(s.busy)
        Button("快速设置") { s.intro = true }
        Spacer()
        Button("打开 Mac 声音设置") {
          NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")!)
        }
      }
    }
    Panel("常见问题") {
      ForEach(
        [
          ("没有听到声音？", "把接收器插好，打开耳机，切到 2.4 GHz。回到「我的耳机」，把它设为输出并确认没有静音。"),
          ("游戏里听不到身后的声音？", "先在「听音模式」选「游戏 7.1」，再启动游戏。选 7.1 扬声器，并关掉游戏自己的耳机环绕。部分游戏只提供左右声道。"),
          ("别人听到的还是原声？", "在「麦克风与变声」选择「用于通话」，点「发送到通话」。把聊天软件里的麦克风改成 BlackHole 2ch。"),
          ("听到两个自己的声音？", "关闭「麦克风与变声」底部的原声回放。也请关闭通话软件里的麦克风试听。"),
          ("想恢复正常播放？", "按 ⌘ 和句号键即可停止声音处理。耳机里保存的调音可以在「声音偏好」单独还原。"),
        ], id: \.0
      ) { pair in
        DisclosureGroup(pair.0) {
          SmallText(pair.1).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
        }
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
    SmallText("Cloud Studio 1.7  ·  独立开发的耳机工具，与 HyperX 无隶属关系。")
  }
}
