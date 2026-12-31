// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import Testing

  @testable import AtlasPackImaging

  /// The search works on sizes, so these need no pictures.
  @Suite("The page search")
  struct PageSearchTests {
    private func sprites(_ sizes: [(Int, Int)]) -> [PageSearch.Sprite] {
      sizes.enumerated().map { index, size in
        .init(name: "sprite_\(index)", size: PixelSize(w: size.0, h: size.1))
      }
    }

    /// Sizes that vary without a pattern the layout could profit from.
    private func scattered(_ count: Int, upTo side: Int) -> [(Int, Int)] {
      var state: UInt64 = 42
      func next() -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return 1 + Int((state >> 33) % UInt64(side))
      }
      return (0..<count).map { _ in (next(), next()) }
    }

    private func coverage(_ layout: PageLayout, _ sprites: [PageSearch.Sprite]) -> Double {
      let covered = layout.placements.keys.reduce(0) { $0 + sprites[$1].size.area }
      return Double(covered) / Double(layout.size.area)
    }

    @Test(
      "sprites keep the padding between them and the border to the edge",
      arguments: [false, true], [PageCompression.lzfse, .astc4x4])
    func gapsAreKept(rotate: Bool, compression: PageCompression) throws {
      var options = PackOptions()
      options.rotate = rotate
      options.compression = compression
      options.maxPageDimension = 256
      options.padding = 6
      options.border = 3
      options.extrude = 3
      let sprites = sprites(scattered(60, upTo: 90))

      let pages = try PageSearch(sprites: sprites, options: options).pages()

      #expect(pages.count > 1)
      #expect(pages.flatMap(\.placements.keys).sorted() == Array(sprites.indices))
      for page in pages {
        for (index, placement) in page.placements {
          let size = sprites[index].size
          let expected = placement.rotated ? PixelSize(w: size.h, h: size.w) : size
          #expect(PixelSize(w: placement.rect.w, h: placement.rect.h) == expected)
        }
        let rects = page.placements.values.map(\.rect)
        for (index, rect) in rects.enumerated() {
          #expect(rect.x >= 3 && rect.y >= 3)
          #expect(rect.maxX <= page.size.w - 3 && rect.maxY <= page.size.h - 3)
          let withGap = PixelRect(x: rect.x, y: rect.y, w: rect.w + 6, h: rect.h + 6)
          for other in rects[(index + 1)...] {
            let otherWithGap = PixelRect(x: other.x, y: other.y, w: other.w + 6, h: other.h + 6)
            #expect(withGap.intersectionArea(with: otherWithGap) == 0)
          }
        }
      }
    }

    /// A block stores what its pixels have in common. With two sprites in one,
    /// each would get colours of the other at its edge.
    @Test("no block of an ASTC page has pixels of two sprites", arguments: [false, true], 0...3)
    func blocksHoldOneSprite(rotate: Bool, extrude: Int) throws {
      var options = PackOptions()
      options.compression = .astc4x4
      options.rotate = rotate
      options.maxPageDimension = 250
      options.extrude = extrude
      options.padding = 2 * extrude
      options.border = extrude + 1

      let pages = try PageSearch(sprites: sprites(scattered(60, upTo: 90)), options: options)
        .pages()
      #expect(pages.count > 1)
      for page in pages {
        let blocksInARow = page.size.w / 4 + 1
        var taken: Set<Int> = []
        for rect in page.placements.values.map(\.rect) {
          for y in (rect.y - extrude) / 4...(rect.maxY + extrude - 1) / 4 {
            for x in (rect.x - extrude) / 4...(rect.maxX + extrude - 1) / 4 {
              #expect(taken.insert(y * blocksInARow + x).inserted)
            }
          }
        }
      }
    }

    /// Two folders with the same files give the same pages, whatever order the
    /// file system lists them in. Every size is there twice: equal sprites are
    /// told apart by their names.
    @Test("the order of the sprites does not change the pages", arguments: [false, true])
    func orderDoesNotMatter(rotate: Bool) throws {
      var options = PackOptions()
      options.rotate = rotate
      options.maxPageDimension = 256
      let sprites = sprites(scattered(25, upTo: 80) + scattered(25, upTo: 80))
      let reversed = Array(sprites.reversed())

      let pages = try PageSearch(sprites: sprites, options: options).pages()
      let pagesReversed = try PageSearch(sprites: reversed, options: options).pages()

      #expect(pages.map(\.size) == pagesReversed.map(\.size))
      for (page, other) in zip(pages, pagesReversed) {
        let byName = Dictionary(
          uniqueKeysWithValues: page.placements.map { (sprites[$0.key].name, $0.value) })
        let otherByName = Dictionary(
          uniqueKeysWithValues: other.placements.map { (reversed[$0.key].name, $0.value) })
        #expect(byName == otherByName)
      }
    }

    /// A strip as wide as the page, over tall sprites. The short-side rule alone
    /// stacks the tall ones, because a full page has less height left over than
    /// width, and leaves three quarters of the page empty.
    @Test("a strip that makes the page wide does not leave it empty")
    func stripOverTallSprites() throws {
      var options = PackOptions()
      options.maxPageDimension = 1024
      let sprites = sprites([(1000, 40)] + Array(repeating: (100, 180), count: 9))
      let pages = try PageSearch(sprites: sprites, options: options).pages()
      #expect(pages.count == 1)
      #expect(coverage(pages[0], sprites) > 0.85)
    }

    /// A wide strip and tall ones: the page has to be as wide as the one and as
    /// high as the others, unless they may lie down.
    @Test("a turned sprite saves the space it would leave empty")
    func rotationSavesSpace() throws {
      let sprites = sprites([(400, 40)] + Array(repeating: (40, 400), count: 3))
      var options = PackOptions()
      let flat = try PageSearch(sprites: sprites, options: options).pages()
      options.rotate = true
      let turned = try PageSearch(sprites: sprites, options: options).pages()

      #expect(coverage(flat[0], sprites) < 0.6)
      #expect(coverage(turned[0], sprites) > 0.9)
      #expect(turned[0].placements.values.contains { $0.rotated })
    }

    /// Turning sprites fills the first pages better, and can leave the last ones
    /// a rest that needs more space than without it.
    @Test("rotation never makes an atlas larger")
    func rotationIsNeverWorse() throws {
      func size(_ pages: [PageLayout]) -> (Int, Int) {
        (pages.count, pages.reduce(0) { $0 + $1.size.area })
      }
      var options = PackOptions()
      options.maxPageDimension = 96
      for count in stride(from: 5, to: 60, by: 9) {
        let sprites = sprites(scattered(count, upTo: 80))
        options.rotate = false
        let flat = try PageSearch(sprites: sprites, options: options).pages()
        options.rotate = true
        let turned = try PageSearch(sprites: sprites, options: options).pages()
        #expect(size(turned) <= size(flat), "\(count) sprites")
      }
    }

    @Test("scattered sizes cover most of their page")
    func scatteredSizesPackTightly() throws {
      let sprites = sprites(scattered(80, upTo: 120))
      let pages = try PageSearch(sprites: sprites, options: PackOptions()).pages()
      #expect(pages.count == 1)
      #expect(coverage(pages[0], sprites) > 0.85)
    }

    @Test("the last page is cut to the sprites left for it")
    func lastPageIsCut() throws {
      var options = PackOptions()
      options.maxPageDimension = 128
      // Four fill a page, so the fifth has one of its own.
      let pages = try PageSearch(
        sprites: sprites(Array(repeating: (60, 60), count: 5)), options: options
      ).pages()
      #expect(pages.map(\.placements.count) == [4, 1])
      #expect(pages[1].size == PixelSize(w: 64, h: 64))
    }

    /// In an ASTC page, a sprite and its padding take whole blocks.
    @Test(
      "a sprite can be as large as a page allows, and not a pixel larger",
      arguments: [(PageCompression.lzfse, 60), (.astc4x4, 58)])
    func largestSprite(compression: PageCompression, largest: Int) throws {
      var options = PackOptions()
      options.compression = compression
      options.maxPageDimension = 64

      let pages = try PageSearch(
        sprites: sprites([(largest, largest), (largest, 5)]), options: options
      ).pages()
      #expect(pages.map(\.placements.count) == [1, 1])
      #expect(pages.allSatisfy { $0.size.w <= 64 && $0.size.h <= 64 })

      do {
        _ = try PageSearch(sprites: sprites([(largest + 1, 5)]), options: options)
        Issue.record("expected a refusal")
      } catch let error as ContractError {
        #expect(error.description.contains("sprite_0"))
        #expect(error.description.contains("\(largest)px"))
        #expect(error.description.contains("--max-size"))
      }
    }
  }

#endif
