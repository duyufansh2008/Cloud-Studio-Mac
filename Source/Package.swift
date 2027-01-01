// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "CloudStudio", platforms: [.macOS("15.0")],
  targets: [
    .target(name: "NoiseEngine", path: "Sources/RNNoise", publicHeadersPath: "include"),
    .target(name: "AudioTapBridge", publicHeadersPath: "include"),
    .target(
      name: "SystemAudioTap", dependencies: ["AudioTapBridge"],
      linkerSettings: [.linkedFramework("AudioToolbox"), .linkedFramework("CoreAudio")]),
    .target(
      name: "HX", dependencies: ["NoiseEngine"], publicHeadersPath: "include",
      linkerSettings: [
        .linkedFramework("CoreAudio"), .linkedFramework("IOKit"), .linkedFramework("AVFAudio"),
        .linkedFramework("Accelerate"),
      ]),
    .executableTarget(name: "CloudStudio", dependencies: ["HX", "SystemAudioTap"]),
  ], cxxLanguageStandard: .cxx17)
