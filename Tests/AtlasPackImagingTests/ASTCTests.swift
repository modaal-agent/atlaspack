// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import Foundation
  import Testing

  @testable import AtlasPackImaging

  /// The blocks that one picture becomes are not the same on every Mac, so
  /// these compare pictures and allow a difference.
  @Suite("ASTC pages")
  struct ASTCTests {
    private func reread(_ image: RGBAImage) throws -> RGBAImage {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      return try PageConverter.Source(contentsOf: directory.write(image, .astc4x4)).image()
    }

    @Test("painted art comes back close to what it was, on a page of any size")
    func isCloseToThePicture() throws {
      let original = SpriteFactory.painting(width: 90, height: 61)
      let page = try reread(original)

      #expect(page.size == original.size)
      #expect(page.meanChannelDifference(from: original) < 2)
      let largest = zip(page.pixels, original.pixels).map { abs(Int($0) - Int($1)) }.max()
      #expect(try #require(largest) < 30)
      // Upside down it is another picture.
      var flipped = RGBAImage(width: 90, height: 61)
      for y in 0..<61 {
        flipped.blit(
          try original.cropped(to: PixelRect(x: 0, y: y, w: 90, h: 1)), x: 0, y: 60 - y)
      }
      #expect(page.meanChannelDifference(from: flipped) > 10)
    }

    @Test("a transparent page stays transparent")
    func transparentPixels() throws {
      let clear = RGBAImage(width: 9, height: 9)
      #expect(try reread(clear).pixels == clear.pixels)
    }

    /// Made again from what they show, the blocks would lose a little more each
    /// time.
    @Test("a page that has its blocks already keeps them")
    func blocksAreKept() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let url = try directory.write(SpriteFactory.painting(width: 50, height: 33), .astc4x4)
      let page = try PageConverter.Source(contentsOf: url)
      #expect(try page.encoded(.astc4x4) == Data(contentsOf: url))
      #expect(try page.encoded(.lzfse) != Data(contentsOf: url))
    }

    @Test("every sprite of an atlas is close to its drawing", arguments: [false, true])
    func spritesOfAnAtlas(rotateAndTrim: Bool) throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let art = try directory.subdirectory("Art")
      var originals: [String: RGBAImage] = [:]
      for (index, size) in [(160, 40), (40, 160), (90, 61), (64, 64)].enumerated() {
        let image = SpriteFactory.painting(width: size.0, height: size.1)
        originals["sprite_\(index)"] = image
        try SpriteFactory.write(image, named: "sprite_\(index)", to: art)
      }
      var options = PackOptions()
      options.compression = .astc4x4
      options.rotate = rotateAndTrim
      options.trim = rotateAndTrim

      let result = try AtlasPacker(options: options).pack(
        sourcesDirectory: art, atlasName: "Test")

      #expect((result.rotatedCount > 0) == rotateAndTrim)
      var page = try #require(result.pages.first)
      page.image = try reread(page.image)
      for entry in page.map.entries {
        let original = try #require(originals[entry.name])
        #expect(try page.drawing(of: entry).meanChannelDifference(from: original) < 3)
      }
    }
  }

#endif
