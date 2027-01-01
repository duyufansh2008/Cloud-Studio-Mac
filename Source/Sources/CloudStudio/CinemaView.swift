import SwiftUI

struct SpeakerField: View {
  let layout: Int
  let angle: Double
  let radius: Double
  let center: CGPoint
  var body: some View {
    let names = ["L", "R", "C", "低", "后左", "后右", "侧左", "侧右", "高左", "高右", "高左", "高右"]
    let angles: [Double] = [
      -30, 30, 0, 0, layout == 6 ? -110 : -145, layout == 6 ? 110 : 145, -90, 90, -40, 40, -140,
      140,
    ]
    ForEach(0..<layout, id: \.self) { i in
      if i != 3 {
        let a = (angle + angles[i]) * Double.pi / 180
        let d = (60 + radius * 0.36) * (i >= 8 ? 0.59 : 1)
        let color = i >= 8 ? Color.cyan : i == 2 ? Color.white : i % 2 == 0 ? coral : mint
        Text(names[i]).font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
          .frame(width: 25, height: 22).background(color, in: Capsule())
          .position(x: center.x + d * sin(a), y: center.y - d * cos(a))
      }
    }
  }
}
struct CinemaView: View {
  let s: Session
  @Bindable var player: Cinema
  @State private var scrubbing: Double?
  var layout: Int { player.chosen?.channels ?? 8 }
  func time(_ v: Double) -> String { String(format: "%02d:%02d", Int(v) / 60, Int(v) % 60) }
  var body: some View {
    Panel("") {
      HStack {
        Image(systemName: "film.stack").foregroundStyle(coral)
        Text(player.file?.lastPathComponent ?? "本地音轨").lineLimit(1).truncationMode(.middle).font(
          .headline)
        Spacer()
        if player.loading { ProgressView().controlSize(.small) }
        Text(player.paused ? "已暂停" : player.status).font(.callout).foregroundStyle(subtle)
        Button("关闭") {
          player.stop()
          player.file = nil
          player.tracks = []
          player.duration = 0
        }
      }
      if !player.tracks.isEmpty {
        Picker(
          "音轨",
          selection: Binding(
            get: { player.selection },
            set: {
              player.stop()
              player.selection = $0
            })
        ) {
          ForEach(player.tracks) { track in Text(track.label).tag(track.id) }
        }
      }
      if player.chosen != nil {
        HStack {
          Button {
            if player.playing { player.pause() } else { s.playMovie() }
          } label: {
            Image(systemName: player.playing && !player.paused ? "pause.fill" : "play.fill").frame(
              width: 20)
          }.disabled(player.chosen == nil || s.output == nil).help("播放或暂停")
          Button {
            player.stop()
          } label: {
            Image(systemName: "stop.fill")
          }.disabled(!player.playing).help("停止")
          Text(time(scrubbing ?? player.position)).monospacedDigit()
          Slider(
            value: Binding(
              get: { min(player.duration, scrubbing ?? player.position) }, set: { scrubbing = $0 }),
            in: 0...max(0.1, player.duration),
            onEditingChanged: { dragging in
              if !dragging, let seek = scrubbing {
                s.playMovie(start: min(seek, max(0, player.duration - 0.2)))
                scrubbing = nil
              }
            }
          ).disabled(player.duration <= 0 || s.output == nil).accessibilityLabel("播放进度")
          Text(player.duration > 0 ? time(player.duration) : "–:–").monospacedDigit()
          Image(systemName: "speaker.wave.2").foregroundStyle(subtle)
          Slider(value: $player.volume, in: 0...1).frame(width: 94).accessibilityLabel("播放器音量")
        }
        if layout >= 6 {
          DisclosureGroup("对白与环境声") {
            VStack(spacing: 10) {
              level("人物对白", $player.mix.center)
              level("环绕声", $player.mix.rear)
              level("低音", $player.mix.bass)
            }.disabled(player.playing)
            if player.playing { SmallText("先停止播放再调整。") }
          }
        }
      }
    }
  }
  func level(_ title: String, _ x: Binding<Double>) -> some View {
    HStack {
      Text(title).frame(width: 58, alignment: .leading)
      Slider(
        value: Binding(get: { x.wrappedValue }, set: { x.wrappedValue = $0.rounded() }), in: -24...0
      ).accessibilityLabel(title)
      Text(String(format: "%.0f dB", x.wrappedValue)).monospacedDigit().frame(
        width: 50, alignment: .trailing)
    }
  }
}
