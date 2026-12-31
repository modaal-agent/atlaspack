// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

@testable import AtlasPackCore

/// A scratch directory that cleans itself up.
struct TemporaryDirectory {
  let url: URL

  init(_ name: String = "atlaspack-tests") throws {
    url = FileManager.default.temporaryDirectory
      .appendingPathComponent("\(name)-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  func cleanUp() {
    try? FileManager.default.removeItem(at: url)
  }

  func file(_ name: String) -> URL { url.appendingPathComponent(name) }

  /// A page of flat colour, written as a real PVR — no image decoder needed,
  /// which is what lets these tests run on Linux.
  ///
  /// `pixels` defaults to zeros, which are transparent black and satisfy every
  /// encoding check trivially; pass your own to exercise one.
  @discardableResult
  func writePage(
    _ name: String, width: Int, height: Int, premultiplied: Bool = true, sRGB: Bool = true,
    pixels: [UInt8]? = nil, compression: PageCompression = .none
  )
    throws -> URL
  {
    let byteCount = compression.format.byteCount(PixelSize(w: width, h: height))
    let container = try PVR.encode(
      pixels: pixels ?? [UInt8](repeating: 0, count: byteCount), width: width, height: height,
      format: compression.format, premultiplied: premultiplied, sRGB: sRGB)
    let target = file(name)
    try (compression.isPacked ? Self.packed(container) : container).write(to: target)
    return target
  }

  /// A packed page of uncompressed blocks. LZFSE has them for bytes that would
  /// not become fewer, and they take no codec.
  static func packed(_ container: Data) throws -> Data {
    let start = try PVR.readHeader(container).pixelDataOffset
    return LZFSE.plainBlock(container.prefix(start))
      + LZFSE.plainBlock(container.dropFirst(start)) + Data("bvx$".utf8)
  }

  /// One image in two encodings, for the premultiplication checks.
  ///
  /// A horizontal alpha ramp at a constant saturated colour: column `x` has
  /// alpha `x % 256`. Partial alpha is the only place the two encodings differ
  /// at all — at 0 and 255 they are the same bytes — so a fixture of flat
  /// colour cannot exercise this and this one is nearly all edge.
  static func rampPixels(width: Int, height: Int, premultiplied: Bool) -> [UInt8] {
    let colour: (r: Int, g: Int, b: Int) = (255, 40, 0)
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for x in 0..<width {
      let alpha = x % 256
      func channel(_ c: Int) -> UInt8 {
        premultiplied ? UInt8((Double(c) * Double(alpha) / 255).rounded()) : UInt8(c)
      }
      // Straight alpha with the colour cleared under fully transparent pixels:
      // what a default packer export looks like, and the case subtle enough to
      // ship. Leaving the colour there instead floods the whole sprite quad,
      // which is unmissable and therefore not the case worth guarding.
      let rgb: (UInt8, UInt8, UInt8) =
        (alpha == 0 && !premultiplied)
        ? (0, 0, 0) : (channel(colour.r), channel(colour.g), channel(colour.b))
      for y in 0..<height {
        let i = (y * width + x) * 4
        pixels[i] = rgb.0
        pixels[i + 1] = rgb.1
        pixels[i + 2] = rgb.2
        pixels[i + 3] = UInt8(alpha)
      }
    }
    return pixels
  }

  @discardableResult
  func write(_ text: String, to name: String) throws -> URL {
    let target = file(name)
    try FileManager.default.createDirectory(
      at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: target)
    return target
  }
}

/// Builds contract JSON without hand-writing it in every test.
enum MapFixture {
  struct Sprite {
    var name: String
    var x: Int
    var y: Int
    var w: Int
    var h: Int
    var rotated = false
    var trimmed = false
    var sourceSize: (w: Int, h: Int)?
    var spriteSourceSize: (x: Int, y: Int, w: Int, h: Int)?
    var pivot: (x: Double, y: Double)?

    init(
      _ name: String, x: Int, y: Int, w: Int, h: Int, rotated: Bool = false,
      trimmed: Bool = false, sourceSize: (w: Int, h: Int)? = nil,
      spriteSourceSize: (x: Int, y: Int, w: Int, h: Int)? = nil,
      pivot: (x: Double, y: Double)? = nil
    ) {
      self.name = name
      self.x = x
      self.y = y
      self.w = w
      self.h = h
      self.rotated = rotated
      self.trimmed = trimmed
      self.sourceSize = sourceSize
      self.spriteSourceSize = spriteSourceSize
      self.pivot = pivot
    }
  }

  static func json(
    sprites: [Sprite],
    pageWidth: Int,
    pageHeight: Int,
    image: String = "Test.1.pvr",
    atlas: String = "Test",
    page: Int = 1,
    app: String = "atlaspack",
    version: String = "1.0",
    format: String = "RGBA8888",
    scale: String = "1",
    digest: String? = nil,
    includeModaal: Bool = true
  ) -> String {
    var frames: [String] = []
    for sprite in sprites {
      let source = sprite.sourceSize ?? (w: sprite.w, h: sprite.h)
      let sss = sprite.spriteSourceSize ?? (x: 0, y: 0, w: sprite.w, h: sprite.h)
      var body = """
            "\(sprite.name)": {
              "frame": {"x":\(sprite.x),"y":\(sprite.y),"w":\(sprite.w),"h":\(sprite.h)},
              "rotated": \(sprite.rotated),
              "trimmed": \(sprite.trimmed),
              "spriteSourceSize": {"x":\(sss.x),"y":\(sss.y),"w":\(sss.w),"h":\(sss.h)},
              "sourceSize": {"w":\(source.w),"h":\(source.h)}
        """
      if let pivot = sprite.pivot {
        body += ",\n      \"pivot\": {\"x\":\(pivot.x),\"y\":\(pivot.y)}"
      }
      body += "\n    }"
      frames.append(body)
    }

    var modaal = ""
    if includeModaal {
      let digestLine = digest.map { ",\n      \"sourceDigest\": \"\($0)\"" } ?? ""
      modaal = """
        ,
            "modaal": {
              "atlas": "\(atlas)",
              "page": \(page),
              "premultiplied": true,
              "colorSpace": "sRGB"\(digestLine)
            }
        """
    }

    return """
      {
        "frames": {
      \(frames.joined(separator: ",\n"))
        },
        "meta": {
          "app": "\(app)",
          "version": "\(version)",
          "image": "\(image)",
          "format": "\(format)",
          "size": {"w":\(pageWidth),"h":\(pageHeight)},
          "scale": "\(scale)"\(modaal)
        }
      }
      """
  }
}

extension Array where Element == Diagnostic {
  func codes(_ severity: Diagnostic.Severity? = nil) -> Set<String> {
    Set(
      lazy.filter { severity == nil || $0.severity == severity! }
        .map(\.code))
  }

  func first(code: String) -> Diagnostic? {
    first { $0.code == code }
  }
}
