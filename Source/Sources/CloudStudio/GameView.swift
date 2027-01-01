import SwiftUI
import SystemAudioTap

struct GameView: View {
  let s: Session
  var reveal: (() -> Void)? = nil
  @Bindable var bus: GameBus
  private var switching: Bool { bus.running || bus.requesting }
  private var selected: Int { bus.selected }
  private var activity: Int { bus.levels.prefix(8).filter { $0 > 0.0001 }.count }
  private func meter(_ i: Int) -> Double { bus.showField ? bus.fieldLevels[i] : bus.levels[i] }
  var body: some View {
    Panel("") {
      HStack {
        Text(bus.showField ? "模拟的声音位置" : "收到的声音").font(.headline)
        Text(bus.running ? (bus.showField ? "立体声扩展" : "原始输入") : "等待启动").font(.callout)
          .foregroundStyle(
            bus.running ? mint : subtle)
        Spacer()
        Button("全部重置") { bus.reset() }
        Button {
          bus.test(GameLane.order)
        } label: {
          Label(
            bus.testing ? "停止试听" : "依次试听", systemImage: bus.testing ? "stop.fill" : "play.fill")
        }.disabled(!bus.running)
      }
      HStack(spacing: 24) {

        VStack(spacing: 4) {
          ForEach(0..<8, id: \.self) { lane in
            row(lane)
          }
        }
      }
      Divider()
      HStack(spacing: 12) {
        Text(GameLane.label[selected]).font(.headline).frame(minWidth: 40, alignment: .leading)
        Slider(
          value: Binding(
            get: { bus.trims[selected] }, set: { bus.trims[selected] = ($0 * 2).rounded() / 2 }),
          in: -24...0
        )
        .accessibilityLabel("这个方向的音量")
        Text(String(format: "%.1f dB", bus.trims[selected])).monospacedDigit().frame(
          width: 65, alignment: .trailing)
        Toggle(
          "只听这路",
          isOn: Binding(get: { bus.solo == selected }, set: { bus.solo = $0 ? selected : nil })
        ).toggleStyle(.button)
        Toggle(
          "静音",
          isOn: Binding(
            get: { bus.muted.contains(selected) },
            set: { on in
              if on {
                bus.muted.insert(selected)
                if bus.solo == selected { bus.solo = nil }
              } else {
                bus.muted.remove(selected)
              }
            })
        ).toggleStyle(.button)
        Button("试听此路") { bus.test([selected]) }.disabled(!bus.running || bus.testing)
      }
      if let i = bus.solo {
        HStack {
          Text("仅监听" + GameLane.label[i] + "声道").foregroundStyle(.orange)
          Spacer()
          Button("恢复全部") { bus.solo = nil }
        }
      }
    }
    Panel("播放偏好") {
      HStack {
        Toggle("使用我的调音", isOn: $bus.withEQ).toggleStyle(.switch)
        Spacer()
        Toggle("优先减少延迟", isOn: $bus.lowDelay).toggleStyle(.switch).disabled(switching)
        Spacer()
        Button("声音偏好") { s.page = 1 }
      }
      if bus.running {
        HStack {
          Text("耳机左").font(.caption)
          Meter(level: bus.levels[8])
          Text("耳机右").font(.caption)
          Meter(level: bus.levels[9])
        }
        if bus.dropouts > 0 || bus.errorCount > 0 { SmallText("如果声音断断续续，请先停止环绕，关掉「优先减少延迟」再启动。") }
      }
      if bus.running {
        Button(bus.routed ? "只让选了声卡的游戏使用环绕" : "让所有应用都使用 7.1") {
          let target = !bus.routed
          s.stopAudio()
          s.refresh()
          bus.useDefault = target
          bus.request(s)
        }
      }
      SmallText("听 Apple Music 的杜比全景声时，建议停止 7.1，让「音乐」直接播放到耳机。")
    }
  }
  func isSilent(_ lane: Int) -> Bool {
    if let solo = bus.solo { return solo != lane }
    return bus.muted.contains(lane)
  }
  func row(_ i: Int) -> some View {
    Button {
      bus.selected = i
    } label: {
      HStack(spacing: 8) {
        Text(GameLane.id[i]).frame(width: 29, alignment: .leading).font(
          .system(size: 11, weight: .semibold, design: .rounded)
        ).foregroundStyle(i == selected ? coral : subtle)
        Text(GameLane.label[i]).frame(width: 30, alignment: .leading).font(.callout)
        Meter(level: meter(i))
        if isSilent(i) {
          Image(systemName: "speaker.slash.fill").frame(width: 55).foregroundStyle(.orange)
        } else {
          Text(meter(i) > 0.0001 ? String(format: "%.1f", 20 * log10(meter(i))) : "—")
            .monospacedDigit().frame(width: 55, alignment: .trailing).font(.caption)
            .foregroundStyle(subtle)
        }
      }.padding(.horizontal, 8).frame(height: 27).background(
        i == selected ? coral.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7)
      ).contentShape(Rectangle())
    }.buttonStyle(.plain).help("点一下，单独调整这个方向的音量")
  }
  var field: some View {
    let coords: [CGPoint] = [
      .init(x: 65, y: 44), .init(x: 205, y: 44), .init(x: 135, y: 24), .init(x: 135, y: 183),
      .init(x: 30, y: 125), .init(x: 240, y: 125), .init(x: 71, y: 210), .init(x: 199, y: 210),
    ]
    let center = CGPoint(x: 135, y: 125)
    return ZStack {
      RoundedRectangle(cornerRadius: 16).fill(base)
      ForEach([58, 104], id: \.self) { r in
        Circle().stroke(.white.opacity(0.1)).frame(width: CGFloat(2 * r))
      }
      ForEach(0..<8, id: \.self) { i in
        let focused = selected == i
        let on = meter(i) > 0.0001
        let color = focused ? coral : on ? mint : Color.white.opacity(0.74)
        Path { p in
          p.move(to: center)
          p.addLine(to: coords[i])
        }.stroke(
          color.opacity(focused ? 0.6 : 0.16),
          style: StrokeStyle(lineWidth: focused ? 1.5 : 1, dash: [4, 3]))
        Button {
          bus.selected = i
          reveal?()
        } label: {
          Text(GameLane.id[i]).font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundStyle(focused || on ? .black : color)
            .frame(width: 39, height: 27)
            .background(focused || on ? color : surface, in: Capsule())
            .overlay(Capsule().stroke(color.opacity(0.25)))
            .shadow(color: on ? mint.opacity(0.4) : .clear, radius: 9)
        }.buttonStyle(.plain).opacity(isSilent(i) ? 0.38 : 1).position(coords[i]).help(
          GameLane.label[i])
      }
      Image(systemName: "headphones").font(.system(size: 24)).frame(width: 48, height: 48)
        .background(surface, in: Circle())
    }
  }
}
