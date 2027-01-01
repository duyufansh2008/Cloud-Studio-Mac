import SwiftUI

struct Equalizer: View {
  @Bindable var s: Session
  @State var name = ""
  @State var saving = false
  @State var deleting = false
  @State var advanced = false
  @State var band = 4
  var key: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  private let names = ["均衡": "日常听歌", "低音增强": "低音更足", "语音聊天": "对白更清楚", "游戏": "游戏脚步"]
  private func load(_ r: BoardRecord) {
    if let i = r.band {
      band = i
      s.curve.gains[i] = r.values[0]
    } else {
      s.curve = Curve(gains: r.values)
      s.selected = r.values.allSatisfy { $0 == 0 } ? "平直" : "上次设置"
    }
    advanced = false
    s.message = "已载入本机记录，未写入耳机。"
  }
  private var presets: some View {
    Menu {
      ForEach(Curve.factory.indices, id: \.self) { i in
        let item = Curve.factory[i].0
        Button(names[item] ?? item) {
          s.preset(item)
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
      Divider()
      Button("另存为…") {
        name = ""
        saving = true
      }
      if s.custom[s.selected] != nil {
        Button("删除当前预设…", role: .destructive) { deleting = true }
      }
      if !s.history.isEmpty {
        Menu("最近保存到耳机") {
          ForEach(s.history) { r in
            Button(r.time.formatted(date: .numeric, time: .shortened) + "   " + r.description) {
              load(r)
            }.disabled(r.band != nil && !s.curve.isSimple)
          }
        }
      }
    } label: {
      Text(s.custom[s.selected] == nil ? (names[s.selected] ?? s.selected) : s.selected)
    }
    .frame(width: 200).accessibilityLabel("音色预设")
  }
  var body: some View {
    Panel("") {
      HStack {
        Text("音色预设").font(.headline)
        presets
        Spacer()
        if s.curve != Curve() {
          Button("恢复平直") {
            s.preset("平直")
            advanced = false
          }
        }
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
      DisclosureGroup("精细调整", isExpanded: $advanced) {
        VStack(spacing: 14) {
          editor
          HStack {
            Text("整体音量").foregroundStyle(subtle)
            Slider(value: $s.curve.trim, in: -12...0, step: 0.5)
            Text(String(format: "%.1f dB", s.curve.trim)).monospacedDigit().frame(width: 66)
            Divider().frame(height: 20).padding(.horizontal, 6)
            Text("立体声宽度").foregroundStyle(subtle)
            Slider(value: $s.curve.width, in: 0...1.6, step: 0.05)
            Text("\(Int((s.curve.width*100).rounded()))%").monospacedDigit().frame(width: 47)
          }
        }.padding(.top, 10)
      }
    }.alert("保存自定预设", isPresented: $saving) {
      TextField("预设名称", text: $name)
      Button("取消", role: .cancel) {}
      Button("保存") { s.store(key) }.disabled(
        key.isEmpty || key.count > 24 || key == "自定义" || names.values.contains(key)
          || s.custom[key] != nil
          || Curve.factory.contains { $0.0 == key })
    } message: {
      Text("名称最多 24 字，不能与已有预设重名。")
    }
    .alert("删除预设“\(s.selected)”？", isPresented: $deleting) {
      Button("取消", role: .cancel) {}
      Button("删除", role: .destructive) { s.store(s.selected, delete: true) }
    }
    if s.hid?.link == 2 && s.hid?.source != 3 {
      Panel("") {
        HStack {
          Text("耳机内的调音").font(.headline)
          Spacer()
          if s.curve.isSimple && s.curve.gains.contains(where: { $0 != 0 }) {
            Button("保存到耳机…") { s.pending = .equalizer(s.curve.gains) }.disabled(!s.ready)
          }
          Button("还原耳机音色…") { s.pending = .equalizer(Array(repeating: 0, count: 10)) }.disabled(
            !s.ready)
        }
        SmallText(
          s.curve.isSimple ? "耳机只保存十个滑块的位置。写入后会覆盖原来的调音，换电脑也会保留。" : "当前音色仅在 Mac 上生效。恢复标准频段后可保存到耳机。")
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
                }
                .accessibilityElement().accessibilityLabel("\(freq) 赫兹").accessibilityValue(
                  "\(db) dB"
                )
                .accessibilityAdjustableAction { direction in
                  s.curve.gains[i] = min(8, max(-8, db + (direction == .increment ? 0.5 : -0.5)))
                }
              let label = freq >= 1000 && freq % 1000 == 0 ? "\(freq/1000)k" : "\(freq)"
              if advanced {
                Button(label) { band = i }.buttonStyle(.plain).foregroundStyle(
                  band == i ? coral : .white
                ).font(.system(size: 12, weight: .medium))
              } else {
                Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(subtle)
              }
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
        if !curve.isSimple {
          Button("恢复标准频段") {
            curve.hz = Curve.centers
            curve.q = Curve().q
            curve.kinds = Curve().kinds
            reset()
          }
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
