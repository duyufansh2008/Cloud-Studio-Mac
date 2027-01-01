import CryptoKit
import Foundation
import HX

// A stream has exactly one audio-thread consumer. The owner survives until HAL has stopped.
final class LocalCharacter: @unchecked Sendable {
  let ptr: OpaquePointer
  static let folder = URL.applicationSupportDirectory.appending(
    path: "Cloud Studio/JVS-rc2", directoryHint: .isDirectory)
  static let files = [
    "embedding_setter.bin": "538996859d1d291851f1690a3be1732d0bc8007e17d4f16c5d9febda2cc22e42",
    "phone_extractor.bin": "2fc0f8f2f9af6a1831a38ee236907c1663a25809ed4368dfc1c88288aab60e63",
    "waveform_generator.bin": "d5f9677f04d720fd8c568f1c9f868ef6f9bd9383dd74a0ac5ebc7435b0c50300",
    "pitch_estimator.bin": "a99cba14478c6e8a8a727191316f0df5ff1951f968316d5e464356aa5b1708f1",
    "speaker_embeddings.bin": "448595dda15a56e8da064c41f49638a76558c95f7e8ab5b602b78cd922277892",
  ]
  static func checked(_ url: URL, _ expected: String) -> Bool {
    guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { return false }
    return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == expected
  }
  static func verified() -> Bool {
    files.allSatisfy { checked(folder.appending(path: $0.key), $0.value) }
  }
  static var available: Bool { csVoiceAvailable() == 1 }
  static var installed: Bool {
    available
      && files.keys.allSatisfy {
        FileManager.default.fileExists(atPath: folder.appending(path: $0).path)
      }
  }
  static func install(progress: @escaping @Sendable (Int) async -> Void) async throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let root = URL(
      string:
        "https://huggingface.co/fierce-cats/beatrice-2.0.0-alpha/resolve/rc.2/rc.0/beatrice_paraphernalia_jvs_156_03000000/"
    )!
    let client = URLSession(configuration: .ephemeral)
    defer { client.finishTasksAndInvalidate() }
    var n = 0
    for (file, expected) in files.sorted(by: { $0.key < $1.key }) {
      let destination = folder.appending(path: file)
      if !checked(destination, expected) {
        let (bytes, r) = try await client.data(from: root.appending(path: file))
        guard (r as? HTTPURLResponse)?.statusCode == 200,
          SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == expected
        else { throw URLError(.cannotDecodeContentData) }
        try bytes.write(to: destination, options: .atomic)
      }
      n += 1
      await progress(n)
    }
  }
  init?(_ id: Int) {
    guard Self.verified(), let stream = csVoiceOpen(Self.folder.path, Int32(id)) else { return nil }
    ptr = stream
  }
  deinit { csVoiceClose(ptr) }
}
