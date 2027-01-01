import SwiftUI

// Original vector drawing for builds without the optional local product photos.
struct HeadsetIllustration: View {
  let finish: String
  var light: Bool { ["White", "Pink", "Purple"].contains(finish) }
  var band: Color { light ? Color(white: 0.90) : Color(white: 0.145) }
  var accent: Color {
    switch finish {
    case "Black": return Color(white: 0.40)
    case "Blue": return Color(red: 0.18, green: 0.55, blue: 0.97)
    case "Pink": return Color(red: 1, green: 0.51, blue: 0.65)
    case "Purple": return Color(red: 0.7, green: 0.46, blue: 1)
    case "White": return Color(white: 0.73)
    default: return coral
    }
  }
  var body: some View {
    ZStack {
      let arc = Path { path in
        path.move(to: CGPoint(x: 49, y: 123))
        path.addCurve(
          to: CGPoint(x: 218, y: 120), control1: CGPoint(x: 33, y: -19),
          control2: CGPoint(x: 239, y: -19))
      }
      arc.stroke(.black.opacity(0.45), style: StrokeStyle(lineWidth: 25, lineCap: .round)).offset(
        y: 4)
      arc.stroke(
        LinearGradient(
          colors: [band, light ? .white : Color(white: 0.34), band], startPoint: .leading,
          endPoint: .trailing), style: StrokeStyle(lineWidth: 20, lineCap: .round))
      arc.stroke(.white.opacity(0.29), lineWidth: 2).offset(y: -7)
      arc.stroke(accent, lineWidth: 3.5).offset(y: 8)
      ForEach([false, true], id: \.self) { right in
        ZStack {
          Capsule().fill(
            LinearGradient(
              colors: [Color(white: 0.08), Color(white: 0.24), .black], startPoint: .leading,
              endPoint: .trailing)
          )
          .frame(width: 44, height: 94).offset(x: right ? -16 : 16)
          RoundedRectangle(cornerRadius: 26).fill(
            LinearGradient(
              colors: [band, light ? .white : Color(white: 0.25), band], startPoint: .topLeading,
              endPoint: .bottomTrailing)
          )
          .frame(width: 50, height: 88).overlay(
            RoundedRectangle(cornerRadius: 26).stroke(.white.opacity(0.21)))
          Capsule().stroke(accent, lineWidth: 3).frame(width: 35, height: 69)
          Image(systemName: "waveform").font(.system(size: 16, weight: .semibold)).foregroundStyle(
            accent)
        }.rotationEffect(.degrees(right ? 15 : -15)).position(x: right ? 209 : 58, y: 145)
      }
      Path { p in
        p.move(to: CGPoint(x: 48, y: 156))
        p.addQuadCurve(to: CGPoint(x: 122, y: 196), control: CGPoint(x: 46, y: 195))
      }.stroke(band, style: StrokeStyle(lineWidth: 7, lineCap: .round))
      Capsule().fill(band).overlay(Capsule().stroke(.white.opacity(0.22))).frame(
        width: 32, height: 14
      ).position(x: 123, y: 196)
    }.frame(width: 270, height: 220).rotationEffect(.degrees(-8)).scaleEffect(0.93).shadow(
      color: .black.opacity(0.26), radius: 8, y: 9
    ).accessibilityLabel("耳机示意图")
  }
}
