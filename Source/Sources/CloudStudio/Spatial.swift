import SwiftUI

struct SpatialView: View {
  @Bindable var s: Session
  private var t: Stage { s.curve.stage }
  var body: some View {
    Panel("") {
      HStack {
        Picker("听感", selection: Binding(get: { t.native }, set: { s.curve.stage.useNative = $0 })) {
          Text("细腻").tag(true)
          Text("省电").tag(false)
        }.pickerStyle(.segmented).frame(width: 240)
        Spacer()
        Button("还原空间设置") { s.curve.stage = Stage(enabled: true, matrix: 12) }
      }
      if t.native {
        Picker("声音位置", selection: Binding(get: { t.layout }, set: { s.curve.stage.matrix = $0 })) {
          Text("面对舞台").tag(2)
          Text("四周环绕").tag(8)
          Text("四周和头顶").tag(12)
        }.pickerStyle(.segmented)
      }
      if !t.native || t.layout == 2 {
        setting("左右宽度", $s.curve.stage.angle, 10...75, "%.0f°")
      }
      if t.native {
        setting(
          "朝向", Binding(get: { t.azimuth ?? 0 }, set: { s.curve.stage.azimuth = $0 }), -180...180,
          "%.0f°")
        if t.layout == 2 {
          setting(
            "高度", Binding(get: { t.elevation ?? 0 }, set: { s.curve.stage.elevation = $0 }),
            -60...60, "%.0f°")
        }
      }
      setting("距离", $s.curve.stage.distance, 0.5...5, "%.1f m")
      setting("回声", $s.curve.stage.room, 0...0.35, "%.2f")
      if t.left != 0 || t.right != 0 {
        setting("左声道", $s.curve.stage.left, -24...0, "%.1f dB")
        setting("右声道", $s.curve.stage.right, -24...0, "%.1f dB")
      }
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
