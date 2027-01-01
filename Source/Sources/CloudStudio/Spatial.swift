import SwiftUI

struct SpatialView: View {
  @Bindable var s: Session
  @State private var spinning = false
  @State private var startBearing = 0.0
  private var t: Stage { s.curve.stage }
  private var native: Bool { t.native }
  private var angle: Double { native ? (t.azimuth ?? 0) : 0 }
  private func preset(_ angle: Double, _ distance: Double, _ room: Double, _ blend: Double) {
    stopSpin()
    var a = Stage(enabled: true, angle: angle, blend: blend, room: room, distance: distance)
    a.useNative = native
    a.matrix = t.matrix
    s.curve.stage = a
  }
  private func stopSpin() {
    if spinning {
      spinning = false
      s.curve.stage.azimuth = startBearing
    }
  }
  private func place(_ point: CGPoint, _ size: CGSize) {
    if !native { return }
    stopSpin()
    let dx = point.x - size.width / 2
    let dy = size.height / 2 - point.y
    guard hypot(dx, dy) > 12 else { return }
    s.curve.stage.azimuth = (atan2(dx, dy) * 180 / Double.pi).rounded()
  }
  var body: some View {
    Panel("") {
      HStack(spacing: 14) {
        Text("空间感").font(.headline)
        Spacer()
        Picker(
          "引擎",
          selection: Binding(
            get: { native },
            set: {
              stopSpin()
              s.curve.stage.useNative = $0
            })
        ) {
          Text("细腻").tag(true)
          Text("省电").tag(false)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 245)
      }
      if native {
        Picker("听感", selection: Binding(get: { t.layout }, set: { s.curve.stage.matrix = $0 })) {
          Text("面对舞台").tag(2)
          Text("四周环绕").tag(8)
          Text("四周和头顶").tag(12)
        }.pickerStyle(.segmented)
      }
      Divider()
      HStack(spacing: 24) {
        VStack(spacing: 9) {
          map.frame(width: 262, height: 242)
          if native {
            HStack {
              Button(spinning ? "停止环绕" : "环绕试听") {
                if spinning {
                  stopSpin()
                } else {
                  startBearing = angle
                  spinning = true
                }
              }.disabled(!s.active || !t.enabled || s.audio.binaural == nil)
              Button("正前方") {
                stopSpin()
                s.curve.stage.azimuth = 0
                s.curve.stage.elevation = 0
              }
            }
          }
        }
        VStack(spacing: 14) {
          HStack {
            Button("近场") { preset(25, 0.9, 0.035, 0.2) }
            Button("客厅") { preset(40, 2.6, 0.13, 0.32) }
            Button("宽广") { preset(58, 4.0, 0.23, 0.2) }
            Spacer()
            Button("重置") {
              stopSpin()
              s.curve.stage = Stage(enabled:true)
            }
          }
          if !native || t.layout == 2 { setting("左右宽度", $s.curve.stage.angle, 10...75, "%.0f°") }
          setting("距离", $s.curve.stage.distance, 0.5...5, "%.1f m")
          if native {
            setting(
              "朝向",
              Binding(
                get: { angle },
                set: {
                  stopSpin()
                  s.curve.stage.azimuth = $0
                }), -180...180, "%.0f°")
            if t.layout == 2 {
              setting(
                "高度", Binding(get: { t.elevation ?? 0 }, set: { s.curve.stage.elevation = $0 }),
                -60...60, "%.0f°")
            } else {
              SmallText(
                t.layout == 12
                  ? "前方保留对白，环境声从四周和头顶传来。适合电影与现场演出。" : "正前方保留对白，侧面和后方加入环境声。适合立体声游戏。")
            }
            setting(
              "环绕强度",
              Binding(get: { (t.strength ?? 1) * 100 }, set: { s.curve.stage.strength = $0 / 100 }),
              0...100, "%.0f%%")
          } else {
            setting("柔和度", $s.curve.stage.blend, 0...0.6, "%.2f")
          }
          setting(native ? "回声" : "回声", $s.curve.stage.room, 0...0.35, "%.2f")
        }
      }
    }
    if !native || t.layout == 2 {
      Panel("左右音量") {
        setting("左声道", $s.curve.stage.left, -24...0, "%.1f dB")
        setting("右声道", $s.curve.stage.right, -24...0, "%.1f dB")
      }
    }
    SmallText(native ? "拖动圆圈调整声音方向。播放音乐时点「环绕试听」，听声音绕你转一圈。" : "想让声音更自然，可以选「客厅」。也可以在声音偏好里保存这套设置。")
    Color.clear
      .frame(height: 0)
      .task(id: spinning) {
        guard spinning else { return }
        for i in 1...480 {
          do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
          if !spinning || !s.active || !t.enabled { break }
          var a = startBearing + Double(i) * 0.75
          if a > 180 { a -= 360 }
          s.curve.stage.azimuth = a
        }
        stopSpin()
      }.onDisappear { stopSpin() }
      .onChange(of: s.page) { _, page in if page != 4 { stopSpin() } }
      .onChange(of: s.intro) { _, intro in if intro { stopSpin() } }
  }
  var map: some View {
    GeometryReader { g in
      let c = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
      let radius = 51 + 9 * t.distance
      let a = angle * Double.pi / 180
      ZStack {
        RoundedRectangle(cornerRadius: 16).fill(base)
        ForEach([38, 68, 98], id: \.self) { r in
          Circle().stroke(.white.opacity(0.11), lineWidth: 1).frame(
            width: CGFloat(r * 2), height: CGFloat(r * 2))
        }
        Path { p in
          p.move(to: CGPoint(x: c.x, y: 23))
          p.addLine(to: CGPoint(x: c.x, y: g.size.height - 23))
          p.move(to: CGPoint(x: c.x - 98, y: c.y))
          p.addLine(to: CGPoint(x: c.x + 98, y: c.y))
        }.stroke(.white.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
        Text("前").position(x: c.x, y: 13)
        Text("后").position(x: c.x, y: g.size.height - 13)
        if native && t.layout > 2 {
          SpeakerField(layout: t.layout, angle: angle, radius: radius, center: c)
        } else {
          ForEach([-1, 1], id: \.self) { i in
            let x = a + Double(i) * t.angle * Double.pi / 180
            let pos = CGPoint(x: c.x + radius * sin(x), y: c.y - radius * cos(x))
            let color = i < 0 ? coral : mint
            Path { p in
              p.move(to: c)
              p.addLine(to: pos)
            }.stroke(color.opacity(0.65), lineWidth: 1.4)
            Text(i < 0 ? "L" : "R").font(.system(size: 12, weight: .bold)).foregroundStyle(.black)
              .frame(width: 25, height: 25).background(color, in: Circle()).shadow(
                color: color.opacity(0.32), radius: 9
              ).position(pos)
          }
        }
        Image(systemName: "headphones").font(.system(size: 23, weight: .medium)).foregroundStyle(
          .white
        ).frame(width: 41, height: 41).background(surface, in: Circle())
      }.foregroundStyle(subtle).font(.caption).contentShape(Rectangle()).gesture(
        DragGesture(minimumDistance: 0).onChanged { place($0.location, g.size) })
    }
  }
  func setting(
    _ text: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ format: String
  ) -> some View {
    HStack(spacing: 9) {
      Text(text).frame(width: 60, alignment: .leading)
      Slider(value: value, in: range).accessibilityLabel(text)
      Text(String(format: format, value.wrappedValue)).monospacedDigit().frame(
        width: 64, alignment: .trailing)
    }
  }
}
