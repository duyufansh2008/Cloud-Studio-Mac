import SwiftUI

struct Equalizer: View {
  @Bindable var s: Session
  @State var name = ""
  @State var saving = false
  @State var deleting = false
  @State var advanced = false
  @State var band = 4
  var key: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  var body: some View {
    Panel("") {
      HStack(spacing: 10) {
        ForEach(["均衡", "低音增强", "语音聊天", "游戏"], id: \.self) { key in
          let icon = [
            "均衡": "music.note", "低音增强": "hifispeaker.fill", "语音聊天": "bubble.left.fill",
            "游戏": "gamecontroller.fill",
          ][key]!
          Button {
            s.preset(key)
            advanced = false
          } label: {
            Label(
              key == "均衡" ? "日常听歌" : key == "低音增强" ? "低音更足" : key == "语音聊天" ? "对白更清楚" : "游戏脚步",
              systemImage: icon
            )
            .font(.callout.weight(.medium)).frame(maxWidth: .infinity).padding(.vertical, 11)
            .foregroundStyle(s.selected == key ? coral : .white.opacity(0.88))
            .background(
              (s.selected == key ? coral : .white).opacity(s.selected == key ? 0.14 : 0.055),
              in: RoundedRectangle(cornerRadius: 10)
            ).contentShape(Rectangle())
          }.buttonStyle(TouchCard())
        }
      }
      HStack {
        Menu {
          ForEach(Curve.factory.indices, id: \.self) { i in
            Button(Curve.factory[i].0) {
              s.preset(Curve.factory[i].0)
              advanced = false
            }
          }
          if !s.custom.isEmpty {
            Divider()
            ForEach(s.custom.keys.sorted(), id: \.self) { n in
              Button(n) {
                s.preset(n)
                advanced = !s.curve.isSimple
              }
            }
          }
        } label: {
          Text(s.selected)
        }.frame(width: 185)
        Button("另存为…") {
          name = ""
          saving = true
        }
        Button(role: .destructive) {
          deleting = true
        } label: {
          Image(systemName: "trash")
        }.disabled(s.custom[s.selected] == nil).help("删除自定预设")
        Spacer()
        Button("还原") {
          s.preset("平直")
          advanced = false
        }
        Toggle("更多调整", isOn: $advanced).toggleStyle(.button)
      }
      Divider()
      HStack {
        Text("低音 · 鼓点")
        Spacer()
        Text("中音 · 人声")
        Spacer()
        Text("高音 · 细节")
      }.font(.callout).foregroundStyle(subtle)
      graph
      if advanced || !s.curve.isSimple { editor }
      if advanced {
        HStack {
          Text("整体音量").foregroundStyle(subtle)
          Slider(value: $s.curve.trim, in: -12...0, step: 0.5)
          Text(String(format: "%.1f dB", s.curve.trim)).monospacedDigit().frame(width: 66)
          Divider().frame(height: 20).padding(.horizontal, 6)
          Text("立体声宽度").foregroundStyle(subtle)
          Slider(value: $s.curve.width, in: 0...1.6, step: 0.05)
          Text("\(Int((s.curve.width*100).rounded()))%").monospacedDigit().frame(width: 47)
        }
      }
    }.alert("保存自定预设", isPresented: $saving) {
      TextField("预设名称", text: $name)
      Button("取消", role: .cancel) {}
      Button("保存") { s.store(key) }.disabled(
        key.isEmpty || key.count > 24 || key == "自定义" || s.custom[key] != nil
          || Curve.factory.contains { $0.0 == key })
    } message: {
      Text("名称最多 24 字，不能与已有预设重名。")
    }
    .alert("删除预设“\(s.selected)”？", isPresented: $deleting) {
      Button("取消", role: .cancel) {}
      Button("删除", role: .destructive) { s.store(s.selected, delete: true) }
    }
    Panel("保存到耳机") {
      SmallText("如果只在这台 Mac 上听，打开系统音效就够了。想带到其他设备上用，可以保存到耳机。这会替换原来的调音，旧设置无法取回。")
      HStack {
        Button("保存到耳机…") { s.pending = .equalizer(s.curve.gains) }.disabled(
          !s.ready || !s.curve.isSimple)
        Button("还原耳机音色…") { s.pending = .equalizer(Array(repeating: 0, count: 10)) }.disabled(
          !s.ready)
        Spacer()
        Text(s.game.running ? "保存会停止 7.1" : s.active ? "保存会停止系统音效" : "只保存十个音量滑块").foregroundStyle(
          subtle
        ).font(.callout)
      }
      if !s.curve.isSimple { SmallText("这个自定义音色只能在 Mac 上使用。选择上面的日常听歌等音色后，就能保存到耳机。") }
      if advanced {
        HStack {
          Picker("单独保存", selection: $band) {
            ForEach(Curve.centers.indices, id: \.self) { i in
              Text("\(Int(Curve.centers[i])) Hz").tag(i)
            }
          }.frame(width: 190)
          Spacer()
          Button("只保存这一项…") { s.pending = .single(band, s.curve.gains[band]) }.disabled(
            !s.ready || !s.curve.isSimple)
        }
      }
    }
    Panel("之前发给耳机的设置") {
      SmallText("只记录这台 Mac 发送过的设置。点「载入」可以再调整，保存后才会改动耳机。")
      if s.history.isEmpty { Text("尚无本机记录").foregroundStyle(subtle) }
      ForEach(s.history) { r in
        HStack(spacing: 12) {
          Text(r.time.formatted(date: .numeric, time: .shortened)).font(.caption).foregroundStyle(
            subtle)
          Text(r.description).font(.system(size: 12, design: .monospaced))
          Spacer()
          Button("载入") {
            if let i = r.band {
              band = i
              s.curve.gains[i] = r.values[0]
            } else {
              s.curve = Curve(gains: r.values)
              advanced = false
              s.selected = r.values.allSatisfy({ $0 == 0 }) ? "平直" : "上次设置"
            }
            s.message = "已载入本机记录，未写入耳机。"
          }.disabled(r.band != nil && !s.curve.isSimple)
        }
      }
    }
  }
  var graph: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading) {
        Text("+8")
        Spacer()
        Text("0")
        Spacer()
        Text("−8")
      }.frame(width: 28, height: 175).foregroundStyle(subtle).font(.caption)
      ZStack {
        VStack(spacing: 0) {
          ForEach(0..<5, id: \.self) { j in
            if j > 0 { Spacer() }
            Rectangle().fill(.white.opacity(j == 2 ? 0.23 : 0.07)).frame(height: 1)
          }
        }.frame(height: 162)
        HStack(spacing: 0) {
          ForEach(0..<10, id: \.self) { i in
            let db = s.curve.gains[i]
            let freq = Int(s.curve.hz[i])
            VStack(spacing: 12) {
              Text(String(format: "%+.1f", db)).font(
                .system(size: 12, weight: .medium, design: .monospaced)
              ).foregroundStyle(db == 0 ? subtle : coral)
              ZStack {
                Capsule().fill(.white.opacity(0.09)).frame(width: 4, height: 162)
                Capsule().fill(coral).frame(width: 4, height: abs(db) * 10.125).offset(
                  y: -db * 5.0625)
                Circle().fill(.white).frame(width: 15, height: 15).shadow(radius: 3).offset(
                  y: -db * 10.125)
              }.frame(maxWidth: .infinity).frame(height: 178).contentShape(Rectangle())
                .gesture(
                  DragGesture(minimumDistance: 0).onChanged { v in
                    band = i
                    s.curve.gains[i] = min(
                      8, max(-8, ((89 - v.location.y) / 10.125 * 10).rounded() / 10))
                  }
                )
                .contextMenu {
                  Button("归零") { s.curve.gains[i] = 0 }
                  Button("微调") {
                    band = i
                    advanced = true
                  }
                }
                .accessibilityElement().accessibilityLabel("\(freq) 赫兹").accessibilityValue(
                  "\(db) dB"
                )
                .accessibilityAdjustableAction { direction in
                  s.curve.gains[i] = min(8, max(-8, db + (direction == .increment ? 0.5 : -0.5)))
                }
              Button(freq >= 1000 && freq % 1000 == 0 ? "\(freq/1000)k" : "\(freq)") {
                band = i
                advanced = true
              }.font(.system(size: 12, weight: .medium)).foregroundStyle(
                (advanced || !s.curve.isSimple) && band == i ? coral : .white
              ).buttonStyle(.plain)
            }.frame(maxWidth: .infinity)
          }
        }
      }
    }
  }
  var editor: some View {
    BandEditor(curve: $s.curve, band: band) { advanced = false }
  }
}
struct BandEditor: View {
  @Binding var curve: Curve
  var band: Int
  var reset: () -> Void
  var body: some View {
    VStack {
      HStack {
        Text("频段 \(band+1)").fontWeight(.medium)
        Picker("", selection: $curve.kinds[band]) {
          Text("钟形").tag(Int32(0))
          Text("低架").tag(Int32(1))
          Text("高架").tag(Int32(2))
        }.labelsHidden().frame(width: 90)
        Stepper(
          String(format: "%.1f dB", curve.gains[band]), value: $curve.gains[band], in: -8...8,
          step: 0.1)
        Spacer()
        Button("恢复标准频段") {
          curve.hz = Curve.centers
          curve.q = Curve().q
          curve.kinds = Curve().kinds
          reset()
        }
      }
      HStack {
        Text("\(Int(curve.hz[band])) Hz").frame(width: 74)
        Slider(
          value: Binding(
            get: { log10(curve.hz[band]) },
            set: { curve.hz[band] = min(20000, max(20, pow(10, $0).rounded())) }),
          in: log10(20.0)...log10(20000.0))
        Text(String(format: "Q %.1f", curve.q[band])).frame(width: 60)
        Slider(value: $curve.q[band], in: 0.2...8, step: 0.1)
      }
    }.padding(12).background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
  }
}
