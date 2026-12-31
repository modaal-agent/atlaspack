// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import Foundation

  @testable import AtlasPackImaging

  struct TemporaryDirectory {
    let url: URL

    init(_ name: String = "atlaspack-imaging-tests") throws {
      url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(name)-\(UUID().uuidString)")
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: url) }

    func file(_ name: String) -> URL { url.appendingPathComponent(name) }

    func subdirectory(_ name: String) throws -> URL {
      let target = file(name)
      try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
      return target
    }

    /// Writes a picture as a page.
    func write(_ image: RGBAImage, _ compression: PageCompression) throws -> URL {
      let url = file("page.\(compression.fileExtension)")
      try PageConverter.encode(image, compression).write(to: url)
      return url
    }
  }

  enum SpriteFactory {
    /// A distinctive opaque pattern: every pixel differs from its neighbours in
    /// all three channels, and the pattern is not symmetric in either axis — so
    /// a flip, a transposition or an off-by-one placement all show up as a
    /// mismatch rather than passing by luck.
    ///
    /// Alpha is 0 or 255 only. Premultiplication is exact at both, so a
    /// PNG round trip is lossless and comparisons can demand equality rather
    /// than a tolerance.
    static func pattern(width: Int, height: Int, seed: Int) -> RGBAImage {
      var image = RGBAImage(width: width, height: height)
      for y in 0..<height {
        for x in 0..<width {
          let offset = image.byteOffset(x: x, y: y)
          image.pixels[offset] = UInt8((x &* 7 &+ seed &* 31) % 251)
          image.pixels[offset + 1] = UInt8((y &* 13 &+ seed &* 17) % 241)
          image.pixels[offset + 2] = UInt8((x &+ y &* 3 &+ seed) % 239)
          image.pixels[offset + 3] = 255
        }
      }
      return image
    }

    /// The same pattern inset inside a fully transparent margin — the shape a
    /// trimming packer is meant to notice.
    static func patternWithMargin(
      contentWidth: Int,
      contentHeight: Int,
      margin: (left: Int, top: Int, right: Int, bottom: Int),
      seed: Int
    ) -> RGBAImage {
      let width = contentWidth + margin.left + margin.right
      let height = contentHeight + margin.top + margin.bottom
      var image = RGBAImage(width: width, height: height)
      let content = pattern(width: contentWidth, height: contentHeight, seed: seed)
      image.blit(content, x: margin.left, y: margin.top)
      return image
    }

    /// Soft colours under a soft round edge, as painted art has them, where
    /// `pattern` is the noise that no format of blocks can keep. Not symmetric
    /// either.
    static func painting(width: Int, height: Int) -> RGBAImage {
      var image = RGBAImage(width: width, height: height)
      for y in 0..<height {
        for x in 0..<width {
          let u = Double(x) / Double(width)
          let v = Double(y) / Double(height)
          let radius = ((u - 0.5) * (u - 0.5) + (v - 0.5) * (v - 0.5)).squareRoot()
          let alpha = min(max((0.5 - radius) * 8, 0), 1)
          let offset = image.byteOffset(x: x, y: y)
          for (channel, value) in [u, v * v, 1 - u * v, 1].enumerated() {
            image.pixels[offset + channel] = UInt8((value * alpha * 255).rounded())
          }
        }
      }
      return image
    }

    @discardableResult
    static func write(_ image: RGBAImage, named name: String, to directory: URL) throws
      -> URL
    {
      let url = directory.appendingPathComponent("\(name).png")
      try image.writePNG(to: url)
      return url
    }
  }

  /// Packs the atlas `Test` and writes it the way `pack` lays it out.
  func pack(_ sources: URL, _ options: PackOptions, to directory: URL) throws {
    let result = try AtlasPacker(options: options).pack(
      sourcesDirectory: sources, atlasName: "Test")
    for (offset, page) in result.pages.enumerated() {
      try PageConverter.encode(page.image, options.compression)
        .write(to: directory.appendingPathComponent(page.map.meta.image))
      let map = AtlasLayout.mapFilename(atlas: "Test", page: offset + 1)
      try page.map.encoded().write(to: directory.appendingPathComponent(map))
    }
  }

  extension Array where Element == Diagnostic {
    func codes(_ severity: Diagnostic.Severity? = nil) -> Set<String> {
      Set(lazy.filter { severity == nil || $0.severity == severity! }.map(\.code))
    }
  }

  extension PackedPage {
    /// The artist's drawing of a sprite, put together again from the page: the
    /// pixels under its rect, turned back, in their place on a clear canvas.
    func drawing(of entry: AtlasMap.Entry) throws -> RGBAImage {
      let frame = entry.frame
      let onPage = try image.cropped(to: frame.sheetRect)
      var drawing = RGBAImage(width: frame.sourceSize.w, height: frame.sourceSize.h)
      for y in 0..<frame.frame.h {
        for x in 0..<frame.frame.w {
          // A quarter turn clockwise puts the sprite's top row on the right.
          let from =
            frame.rotated
            ? onPage.byteOffset(x: frame.frame.h - 1 - y, y: x)
            : onPage.byteOffset(x: x, y: y)
          let to = drawing.byteOffset(
            x: x + frame.spriteSourceSize.x, y: y + frame.spriteSourceSize.y)
          drawing.pixels.replaceSubrange(to..<to + 4, with: onPage.pixels[from..<from + 4])
        }
      }
      return drawing
    }
  }

  extension RGBAImage {
    /// Mean absolute per-channel difference, the same measure the node harness
    /// used. Zero means byte-identical.
    func meanChannelDifference(from other: RGBAImage) -> Double {
      guard width == other.width, height == other.height else { return .infinity }
      guard !pixels.isEmpty else { return 0 }
      var total = 0
      for index in pixels.indices {
        total += abs(Int(pixels[index]) - Int(other.pixels[index]))
      }
      return Double(total) / Double(pixels.count)
    }
  }

#endif
