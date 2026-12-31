// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import Foundation
  import Testing

  @testable import AtlasPackImaging

  @Suite("Packing")
  struct PackTests {
    /// Writes `count` differently-sized sprites and returns their directory.
    private func makeArtwork(
      in directory: TemporaryDirectory,
      count: Int = 12,
      named prefix: String = "sprite"
    ) throws -> (url: URL, originals: [String: RGBAImage]) {
      let art = try directory.subdirectory("Art")
      var originals: [String: RGBAImage] = [:]
      for index in 0..<count {
        // Deliberately varied and non-square, including long thin strips —
        // the shapes that expose placement bugs.
        let width = 4 + (index * 7) % 40
        let height = 4 + (index * 11) % 33
        let name = "\(prefix)_\(index)"
        // Every other one has a transparent margin, on some of its sides.
        let image =
          index.isMultiple(of: 2)
          ? SpriteFactory.pattern(width: width, height: height, seed: index)
          : SpriteFactory.patternWithMargin(
            contentWidth: width, contentHeight: height,
            margin: (left: index % 5, top: index % 3, right: index % 7, bottom: index % 2),
            seed: index)
        try SpriteFactory.write(image, named: name, to: art)
        originals[name] = image
      }
      return (art, originals)
    }

    /// The page of an atlas that fits one.
    private func onlyPage(of result: PackResult) throws -> PackedPage {
      try #require(result.pages.count == 1)
      return result.pages[0]
    }

    /// **The assertion that matters.** Packing is only correct if the pixels
    /// under each recorded rect are the artist's pixels — the map being
    /// internally consistent proves nothing, which is exactly how a real
    /// export shipped three silently-shrunken sprites.
    @Test(
      "every sprite lands byte-identical at the rect the map records",
      arguments: [false, true], [false, true])
    func packedPixelsMatchTheirSources(rotate: Bool, trim: Bool) throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      var artwork = try makeArtwork(in: directory, count: 22)
      // A wide sprite and a tall one, which lie side by side when one is turned.
      for (name, size) in ["wide": (120, 9), "tall": (9, 120)] {
        let image = SpriteFactory.pattern(width: size.0, height: size.1, seed: size.0)
        try SpriteFactory.write(image, named: name, to: artwork.url)
        artwork.originals[name] = image
      }

      let result = try AtlasPacker(options: turning(rotate, trimming: trim)).pack(
        sourcesDirectory: artwork.url, atlasName: "Test")
      let page = try onlyPage(of: result)

      #expect(page.map.entries.count == 24)
      for entry in page.map.entries {
        let original = try #require(artwork.originals[entry.name])
        #expect(entry.frame.sourceSize == original.size)
        #expect(
          try page.drawing(of: entry).meanChannelDifference(from: original) == 0,
          "sprite '\(entry.name)' does not match its source")
      }
      // Without the options an atlas is flat: a texture over a sprite's rect
      // is the sprite.
      #expect((result.rotatedCount > 0) == rotate)
      #expect((result.trimmedCount > 0) == trim)
    }

    private func turning(_ rotate: Bool, trimming trim: Bool) -> PackOptions {
      var options = PackOptions()
      options.rotate = rotate
      options.trim = trim
      return options
    }

    /// The pixel left at the edge is what linear filtering blends the visible
    /// ones with, as in the whole drawing.
    @Test("trimming leaves one transparent pixel on each side that has one")
    func trimmedPart() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let art = try directory.subdirectory("Art")
      try SpriteFactory.write(
        SpriteFactory.patternWithMargin(
          contentWidth: 10, contentHeight: 8, margin: (left: 5, top: 1, right: 2, bottom: 0),
          seed: 1), named: "leaf", to: art)
      // One pixel of margin all around is what stays, so there is nothing to cut.
      try SpriteFactory.write(
        SpriteFactory.patternWithMargin(
          contentWidth: 10, contentHeight: 8, margin: (left: 1, top: 1, right: 1, bottom: 1),
          seed: 2), named: "stone", to: art)
      try SpriteFactory.write(RGBAImage(width: 30, height: 20), named: "nothing", to: art)

      let page = try onlyPage(
        of: AtlasPacker(options: turning(false, trimming: true)).pack(
          sourcesDirectory: art, atlasName: "Test"))

      let leaf = try #require(page.map["leaf"])
      #expect(leaf.trimmed)
      #expect(leaf.sourceSize == PixelSize(w: 17, h: 9))
      #expect(leaf.spriteSourceSize == PixelRect(x: 4, y: 0, w: 12, h: 9))
      let stone = try #require(page.map["stone"])
      #expect(!stone.trimmed)
      #expect(stone.sourceSize == PixelSize(w: 12, h: 10))
      let nothing = try #require(page.map["nothing"])
      #expect(nothing.trimmed)
      #expect(nothing.sourceSize == PixelSize(w: 30, h: 20))
      #expect(nothing.spriteSourceSize == PixelRect(x: 0, y: 0, w: 1, h: 1))
    }

    @Test("no two sprites are placed on top of each other", arguments: [false, true])
    func placementsDoNotOverlap(rotate: Bool) throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let artwork = try makeArtwork(in: directory, count: 24)

      let page = try onlyPage(
        of: AtlasPacker(options: turning(rotate, trimming: false)).pack(
          sourcesDirectory: artwork.url, atlasName: "Test"))
      let rects = page.map.entries.map(\.frame.sheetRect)
      for i in rects.indices {
        for j in rects.index(after: i)..<rects.endIndex {
          #expect(rects[i].intersectionArea(with: rects[j]) == 0)
        }
      }
    }

    @Test("everything sits inside the page it declares", arguments: [false, true])
    func placementsAreInBounds(rotate: Bool) throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let artwork = try makeArtwork(in: directory, count: 20)

      let page = try onlyPage(
        of: AtlasPacker(options: turning(rotate, trimming: false)).pack(
          sourcesDirectory: artwork.url, atlasName: "Test"))
      let size = page.map.meta.size
      #expect(page.image.size == size)
      for entry in page.map.entries {
        let rect = entry.frame.sheetRect
        #expect(rect.x >= 0 && rect.y >= 0)
        #expect(rect.maxX <= size.w && rect.maxY <= size.h)
      }
    }

    /// Committed artifacts land in diffs and in code review; a packer that
    /// reshuffles on every run makes both useless.
    @Test("two runs over the same artwork produce identical output", arguments: [false, true])
    func packIsDeterministic(rotateAndTrim: Bool) throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let artwork = try makeArtwork(in: directory, count: 18)
      let packer = AtlasPacker(options: turning(rotateAndTrim, trimming: rotateAndTrim))

      let first = try onlyPage(
        of: packer.pack(sourcesDirectory: artwork.url, atlasName: "Test"))
      let second = try onlyPage(
        of: packer.pack(sourcesDirectory: artwork.url, atlasName: "Test"))

      #expect(first.map.encoded() == second.map.encoded())
      #expect(first.image.pixels == second.image.pixels)
      #expect(first.map.meta.modaal?.sourceDigest == second.map.meta.modaal?.sourceDigest)
    }

    /// Guards the page-size search. Packing into the full 4096 bin and
    /// shrinking to whatever came out gave 50% coverage on inputs like this —
    /// a page half full of nothing, in a pipeline whose whole subject is
    /// resident megabytes.
    @Test("a small atlas is packed tightly, not left half empty")
    func coverageStaysHigh() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let artwork = try makeArtwork(in: directory, count: 20)

      let result = try AtlasPacker().pack(sourcesDirectory: artwork.url, atlasName: "T")
      #expect(
        result.coverage > 0.6,
        "coverage fell to \(String(format: "%.1f", result.coverage * 100))%")
    }

    @Test("the page is a multiple of four, and neither squared nor a power of two")
    func pageIsRoundedToMultipleOfFour() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let artwork = try makeArtwork(in: directory, count: 7)

      let page = try onlyPage(
        of: AtlasPacker().pack(sourcesDirectory: artwork.url, atlasName: "Test"))
      #expect(page.map.meta.size.w % 4 == 0)
      #expect(page.map.meta.size.h % 4 == 0)
    }

    @Test("a sprite larger than the page is refused by name")
    func oversizedSpriteIsRefused() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let art = try directory.subdirectory("Art")
      try SpriteFactory.write(
        SpriteFactory.pattern(width: 200, height: 10, seed: 1), named: "wide", to: art)

      var options = PackOptions()
      options.maxPageDimension = 64
      do {
        _ = try AtlasPacker(options: options).pack(sourcesDirectory: art, atlasName: "T")
        Issue.record("expected a refusal")
      } catch let error as ContractError {
        #expect(error.description.contains("wide"))
      }
    }

    @Test("padding smaller than two extrusions is refused before any work")
    func inconsistentGutterIsRefused() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let artwork = try makeArtwork(in: directory, count: 2)

      var options = PackOptions()
      options.padding = 1
      options.extrude = 2
      #expect(throws: ContractError.self) {
        try AtlasPacker(options: options).pack(
          sourcesDirectory: artwork.url, atlasName: "T")
      }
    }

    /// The extruded pixels live outside the recorded rect and exist only to be
    /// what a linear sampler finds when it reaches past the edge.
    @Test("extrusion repeats the edge without touching the sprite")
    func extrusionSurroundsWithoutCorrupting() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let art = try directory.subdirectory("Art")
      let original = SpriteFactory.pattern(width: 8, height: 6, seed: 5)
      try SpriteFactory.write(original, named: "only", to: art)

      var options = PackOptions()
      options.extrude = 2
      options.padding = 4
      options.border = 2
      let page = try onlyPage(
        of: AtlasPacker(options: options).pack(sourcesDirectory: art, atlasName: "T"))

      let rect = try #require(page.map["only"]).sheetRect
      // The sprite itself is untouched.
      #expect(try page.image.cropped(to: rect).meanChannelDifference(from: original) == 0)

      // And the pixel just left of it repeats the sprite's left column.
      let inside = page.image.byteOffset(x: rect.x, y: rect.y + 2)
      let outside = page.image.byteOffset(x: rect.x - 1, y: rect.y + 2)
      #expect(page.image.pixels[inside] == page.image.pixels[outside])
      #expect(page.image.pixels[inside + 1] == page.image.pixels[outside + 1])

      let above = page.image.byteOffset(x: rect.x + 3, y: rect.y - 1)
      let top = page.image.byteOffset(x: rect.x + 3, y: rect.y)
      #expect(page.image.pixels[above] == page.image.pixels[top])
    }

    @Test(
      "packed output satisfies the contract it was written against", arguments: [false, true])
    func packedOutputValidates(rotateAndTrim: Bool) throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let artwork = try makeArtwork(in: directory, count: 14)
      let out = try directory.subdirectory("Atlases")

      try write(
        AtlasPacker(options: turning(rotateAndTrim, trimming: rotateAndTrim)).pack(
          sourcesDirectory: artwork.url, atlasName: "Test"), to: out)

      let atlases = try AtlasLayout.load(paths: [out])
      let diagnostics = AtlasValidator().validate(
        atlases[0], sourcesDirectory: artwork.url, probe: ImageIOSpriteProbe())
      #expect(!diagnostics.hasErrors, "\(diagnostics.map(\.formatted))")
    }

    @Test("sprites in subdirectories keep their relative names")
    func nestedSpritesKeepPaths() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let art = try directory.subdirectory("Art")
      let nested = art.appendingPathComponent("ui")
      try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
      try SpriteFactory.write(
        SpriteFactory.pattern(width: 8, height: 8, seed: 1), named: "button", to: nested)
      try SpriteFactory.write(
        SpriteFactory.pattern(width: 8, height: 8, seed: 2), named: "board", to: art)

      let page = try onlyPage(
        of: AtlasPacker().pack(sourcesDirectory: art, atlasName: "T"))
      #expect(page.map.names == ["board", "ui/button"])
    }
  }

  @Suite("Several pages")
  struct SeveralPagesTests {
    /// Artwork that takes several pages of the size `smallPages` sets.
    private func makeArtwork(
      in directory: TemporaryDirectory, count: Int = 24
    ) throws -> (url: URL, originals: [String: RGBAImage]) {
      let art = try directory.subdirectory("Art")
      var originals: [String: RGBAImage] = [:]
      for index in 0..<count {
        let image = SpriteFactory.pattern(
          width: 12 + (index * 7) % 40, height: 12 + (index * 11) % 33, seed: index)
        let name = "sprite_\(index)"
        try SpriteFactory.write(image, named: name, to: art)
        originals[name] = image
      }
      return (art, originals)
    }

    private var smallPages: PackOptions {
      var options = PackOptions()
      options.maxPageDimension = 96
      return options
    }

    @Test("artwork that does not fit one page takes more, each sprite on one of them")
    func everySpriteIsPackedOnce() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let artwork = try makeArtwork(in: directory)

      let result = try AtlasPacker(options: smallPages).pack(
        sourcesDirectory: artwork.url, atlasName: "Test")

      #expect(result.pages.count > 1)
      #expect(result.spriteNames.sorted() == artwork.originals.keys.sorted())
      for page in result.pages {
        #expect(page.image.size == page.map.meta.size)
        #expect(page.map.meta.size.w <= 96 && page.map.meta.size.h <= 96)
        for entry in page.map.entries {
          let original = try #require(artwork.originals[entry.name])
          let cropped = try page.image.cropped(to: entry.frame.sheetRect)
          #expect(
            cropped.meanChannelDifference(from: original) == 0,
            "sprite '\(entry.name)' does not match its source")
        }
      }
    }

    /// A loader opens `<Atlas>.1`, `<Atlas>.2`, … up to the first number that is
    /// not there, and `verify` tells the pages of one run by their digest.
    @Test("pages are numbered from 1 and carry one digest")
    func pagesFormOneAtlas() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let artwork = try makeArtwork(in: directory)

      let result = try AtlasPacker(options: smallPages).pack(
        sourcesDirectory: artwork.url, atlasName: "Test")

      #expect(result.pages.map { $0.map.meta.modaal?.page } == Array(1...result.pages.count))
      #expect(
        result.pages.map(\.map.meta.image)
          == (1...result.pages.count).map { "Test.\($0).pvr" })
      #expect(Set(result.pages.map { $0.map.meta.modaal?.sourceDigest }).count == 1)
    }

    @Test("two runs over the same artwork produce identical pages")
    func severalPagesAreDeterministic() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let artwork = try makeArtwork(in: directory)
      let packer = AtlasPacker(options: smallPages)

      let first = try packer.pack(sourcesDirectory: artwork.url, atlasName: "Test")
      let second = try packer.pack(sourcesDirectory: artwork.url, atlasName: "Test")

      #expect(first.pages.map { $0.map.encoded() } == second.pages.map { $0.map.encoded() })
      #expect(first.pages.map(\.image.pixels) == second.pages.map(\.image.pixels))
    }

    @Test("several pages satisfy the contract")
    func severalPagesValidate() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let artwork = try makeArtwork(in: directory)
      let out = try directory.subdirectory("Atlases")
      try write(
        AtlasPacker(options: smallPages).pack(
          sourcesDirectory: artwork.url, atlasName: "Test"), to: out)

      let atlases = try AtlasLayout.load(paths: [out])
      let diagnostics = AtlasValidator().validate(
        atlases[0], sourcesDirectory: artwork.url, probe: ImageIOSpriteProbe())
      #expect(!diagnostics.hasErrors, "\(diagnostics.map(\.formatted))")
      #expect(!diagnostics.codes().contains("sources.unpacked"))
    }

    @Test("a limit the artwork needs changes nothing, a lower one is an error")
    func pageLimit() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let artwork = try makeArtwork(in: directory)
      var options = smallPages
      let free = try AtlasPacker(options: options).pack(
        sourcesDirectory: artwork.url, atlasName: "Test")

      options.maxPages = free.pages.count
      let limited = try AtlasPacker(options: options).pack(
        sourcesDirectory: artwork.url, atlasName: "Test")
      #expect(limited.pages.map { $0.map.encoded() } == free.pages.map { $0.map.encoded() })

      options.maxPages = free.pages.count - 1
      #expect(throws: ContractError.self) {
        try AtlasPacker(options: options).pack(sourcesDirectory: artwork.url, atlasName: "Test")
      }
      options.maxPages = 0
      #expect(throws: ContractError.self) {
        try AtlasPacker(options: options).pack(sourcesDirectory: artwork.url, atlasName: "Test")
      }
    }

    /// Someone who set a limit reads this message when the artwork outgrows it.
    @Test("the error of a limit names a sprite, the option and a split")
    func overflowIsExplained() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let art = try directory.subdirectory("Art")
      for index in 0..<6 {
        try SpriteFactory.write(
          SpriteFactory.pattern(width: 60, height: 60, seed: index),
          named: "big_\(index)", to: art)
      }

      var options = PackOptions()
      options.maxPageDimension = 128  // room for four of them
      options.maxPages = 1

      do {
        _ = try AtlasPacker(options: options).pack(
          sourcesDirectory: art, atlasName: "Test")
        Issue.record("expected the pack to overflow")
      } catch let error as ContractError {
        #expect(error.description.contains("big_"))
        #expect(error.description.contains("does not fit"))
        #expect(error.description.contains("4 of 6 sprites"))
        #expect(error.description.contains("--max-pages"))
        #expect(error.description.lowercased().contains("split"))
      }
    }
  }

  @Suite("Checks that need the artwork")
  struct SourceComparisonTests {
    /// The `Crop` finding, as a test. `Crop` removes the transparent margin and
    /// records nothing, so the map is perfectly self-consistent about a sprite
    /// that is quietly the wrong size. Only a comparison against the original
    /// file catches it.
    @Test("a Crop-shaped map is caught against the artwork")
    func detectsCropShapedOutput() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let art = try directory.subdirectory("Art")
      let out = try directory.subdirectory("Atlases")

      // The artist drew 20×20; the map claims an untrimmed 18×19.
      try SpriteFactory.write(
        SpriteFactory.pattern(width: 20, height: 20, seed: 1), named: "hero", to: art)

      let map = AtlasMap(
        entries: [
          AtlasMap.Entry(
            name: "hero", producerName: "hero.png",
            frame: Frame(frame: PixelRect(x: 0, y: 0, w: 18, h: 19)))
        ],
        meta: Meta(
          app: "atlaspack", version: "1.0", image: "T.1.pvr", format: "RGBA8888",
          size: PixelSize(w: 64, h: 64), scale: "1",
          modaal: ModaalMeta(
            premultiplied: true, colorSpace: "sRGB", sourceDigest: nil, page: 1,
            atlas: "T")))
      try PVR.encode(
        pixels: [UInt8](repeating: 0, count: 64 * 64 * 4), width: 64, height: 64
      ).write(to: out.appendingPathComponent("T.1.pvr"))
      try map.encoded().write(to: out.appendingPathComponent("T.1.json"))

      let atlases = try AtlasLayout.load(paths: [out])
      let diagnostics = AtlasValidator().validate(
        atlases[0], sourcesDirectory: art, probe: ImageIOSpriteProbe())

      let cropped = try #require(diagnostics.first { $0.code == "sprite.cropped" })
      #expect(cropped.message.contains("hero"))
      #expect(cropped.message.contains("Trim"))
    }

    /// Raising the trim threshold makes Trim eat the soft edge of a glow — a
    /// visible clip that no structural check can see, because the map is
    /// perfectly consistent about the smaller sprite.
    @Test("over-trimming past the transparent margin is caught")
    func detectsOverTrimming() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let art = try directory.subdirectory("Art")
      let out = try directory.subdirectory("Atlases")

      // 10×10 of content inside a 4px margin on every side: 18×18 overall.
      let sprite = SpriteFactory.patternWithMargin(
        contentWidth: 10, contentHeight: 10,
        margin: (left: 4, top: 4, right: 4, bottom: 4), seed: 2)
      try SpriteFactory.write(sprite, named: "glow", to: art)

      // The map keeps only 8×8, cutting two columns of real content.
      let map = AtlasMap(
        entries: [
          AtlasMap.Entry(
            name: "glow", producerName: "glow.png",
            frame: Frame(
              frame: PixelRect(x: 0, y: 0, w: 8, h: 8),
              trimmed: true,
              spriteSourceSize: PixelRect(x: 5, y: 5, w: 8, h: 8),
              sourceSize: PixelSize(w: 18, h: 18)))
        ],
        meta: Meta(
          app: "atlaspack", version: "1.0", image: "T.1.pvr", format: "RGBA8888",
          size: PixelSize(w: 64, h: 64), scale: "1",
          modaal: ModaalMeta(
            premultiplied: true, colorSpace: "sRGB", sourceDigest: nil, page: 1,
            atlas: "T")))
      try PVR.encode(
        pixels: [UInt8](repeating: 0, count: 64 * 64 * 4), width: 64, height: 64
      ).write(to: out.appendingPathComponent("T.1.pvr"))
      try map.encoded().write(to: out.appendingPathComponent("T.1.json"))

      let atlases = try AtlasLayout.load(paths: [out])
      let diagnostics = AtlasValidator().validate(
        atlases[0], sourcesDirectory: art, probe: ImageIOSpriteProbe())
      #expect(diagnostics.codes().contains("sprite.over-trimmed"))
    }

    @Test("a correctly trimmed sprite passes the same check")
    func correctTrimPasses() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      let art = try directory.subdirectory("Art")
      let out = try directory.subdirectory("Atlases")

      let sprite = SpriteFactory.patternWithMargin(
        contentWidth: 10, contentHeight: 10,
        margin: (left: 4, top: 3, right: 4, bottom: 5), seed: 2)
      try SpriteFactory.write(sprite, named: "glow", to: art)

      let map = AtlasMap(
        entries: [
          AtlasMap.Entry(
            name: "glow", producerName: "glow.png",
            frame: Frame(
              frame: PixelRect(x: 0, y: 0, w: 10, h: 10),
              trimmed: true,
              spriteSourceSize: PixelRect(x: 4, y: 3, w: 10, h: 10),
              sourceSize: PixelSize(w: 18, h: 18)))
        ],
        meta: Meta(
          app: "atlaspack", version: "1.0", image: "T.1.pvr", format: "RGBA8888",
          size: PixelSize(w: 64, h: 64), scale: "1",
          modaal: ModaalMeta(
            premultiplied: true, colorSpace: "sRGB", sourceDigest: nil, page: 1,
            atlas: "T")))
      try PVR.encode(
        pixels: [UInt8](repeating: 0, count: 64 * 64 * 4), width: 64, height: 64
      ).write(to: out.appendingPathComponent("T.1.pvr"))
      try map.encoded().write(to: out.appendingPathComponent("T.1.json"))

      let atlases = try AtlasLayout.load(paths: [out])
      let diagnostics = AtlasValidator().validate(
        atlases[0], sourcesDirectory: art, probe: ImageIOSpriteProbe())
      #expect(!diagnostics.codes().contains("sprite.over-trimmed"))
      #expect(!diagnostics.codes().contains("sprite.cropped"))
    }

    @Test("the alpha bounding box finds the content inside a margin")
    func opaqueBoundsFindsContent() throws {
      let sprite = SpriteFactory.patternWithMargin(
        contentWidth: 6, contentHeight: 4,
        margin: (left: 3, top: 2, right: 1, bottom: 5), seed: 1)
      #expect(
        sprite.opaqueBounds(alphaThreshold: 1) == PixelRect(x: 3, y: 2, w: 6, h: 4))
    }

    @Test("a fully transparent sprite has empty bounds")
    func emptyBoundsForBlankSprite() {
      let blank = RGBAImage(width: 8, height: 8)
      #expect(blank.opaqueBounds(alphaThreshold: 1) == PixelRect(x: 0, y: 0, w: 0, h: 0))
    }
  }

#endif
