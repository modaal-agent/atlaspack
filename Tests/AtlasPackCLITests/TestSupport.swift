// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import AtlasPackCore
import Foundation
import Testing

@testable import AtlasPackCLI

/// The suites that run commands are extensions of this one: `Output.quiet`
/// belongs to the process, so one command runs at a time.
@Suite("The command line", .serialized)
struct CommandLineTests {}

/// A scratch directory that cleans itself up.
struct TemporaryDirectory {
  let url: URL

  init() throws {
    url = FileManager.default.temporaryDirectory
      .appendingPathComponent("atlaspack-cli-tests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  func cleanUp() { try? FileManager.default.removeItem(at: url) }

  func path(_ name: String) -> String { url.appendingPathComponent(name).path }

  func text(_ name: String) throws -> String {
    try String(contentsOfFile: path(name), encoding: .utf8)
  }

  /// The file names in a subdirectory, sorted; empty when it does not exist.
  func files(in name: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: path(name))) ?? []).sorted()
  }

  /// Writes one page of an atlas by hand: a row of 18×18 sprites, transparent,
  /// not packed. Needs no image decoder, so what reads it can run on Linux.
  func writePage(
    _ page: Int, of atlas: String, sprites: [String], to directory: String,
    digest: String = "sha256:0"
  ) throws {
    let size = PixelSize(w: 20 * sprites.count, h: 20)
    let out = url.appendingPathComponent(directory)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    let image = AtlasLayout.pageFilename(atlas: atlas, page: page, compression: .none)
    let map = AtlasMap(
      entries: sprites.enumerated().map { index, name in
        AtlasMap.Entry(
          name: name, producerName: name,
          frame: Frame(frame: PixelRect(x: 1 + index * 20, y: 1, w: 18, h: 18)))
      },
      meta: Meta(
        app: "atlaspack", version: "1.0", image: image, format: "RGBA8888", size: size,
        scale: "1",
        modaal: ModaalMeta(
          premultiplied: true, colorSpace: "sRGB", sourceDigest: digest, page: page,
          atlas: atlas)))
    try map.encoded().write(
      to: out.appendingPathComponent(AtlasLayout.mapFilename(atlas: atlas, page: page)))
    try PVR.encode(
      pixels: [UInt8](repeating: 0, count: size.area * 4), width: size.w, height: size.h
    ).write(to: out.appendingPathComponent(image))
  }
}
