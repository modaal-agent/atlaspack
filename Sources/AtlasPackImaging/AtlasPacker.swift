// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import Foundation

  public struct PackOptions: Sendable {
    /// The safe universal texture ceiling, and at 64 MiB decoded also the
    /// per-page memory line.
    public var maxPageDimension = 4096
    /// Gap between neighbouring sprites. Must leave room for both of their
    /// extrusions, so at least twice `extrude`.
    public var padding = 2
    /// Edge pixels repeated outward, against linear-filter bleed.
    public var extrude = 1
    /// Gap between the sprites and the page edge.
    public var border = 1
    /// Page dimensions are rounded up to a multiple of this.
    ///
    /// Not to a power of two and not to a square: neither is needed by
    /// SpriteKit on any device this targets, and both cost real resident bytes
    /// — 4096×4096 versus 4056×3848 was 4.46 MiB on one measured atlas.
    public var sizeMultiple = 4
    /// The most pages the atlas may take; nil is as many as the artwork needs.
    ///
    /// Every page of an atlas loads with it, so this is the atlas's memory
    /// budget: at the default page size, one page is at most 64 MiB decoded.
    public var maxPages: Int?
    /// Whether a sprite may lie a quarter turn clockwise where the page gets
    /// smaller by it.
    ///
    /// Off, because a texture over a part of the page cannot turn it back: a
    /// rotated sprite needs a node that does.
    public var rotate = false
    /// Whether to leave out the transparent margin of a sprite.
    ///
    /// Off, because a texture over a part of the page is smaller than the
    /// artist's drawing then: a trimmed sprite needs a node that puts the part
    /// back in its place.
    public var trim = false
    /// How the pages are stored.
    public var compression = PageCompression.lzfse

    public init() {}
  }

  /// One page of a packed atlas, with the map that names its sprites.
  public struct PackedPage: Sendable {
    public var map: AtlasMap
    public var image: RGBAImage
    /// Pixels covered by sprites, for reporting.
    public var coveredArea: Int
  }

  public struct PackResult: Sendable {
    /// In page order, numbered from 1.
    public var pages: [PackedPage]

    /// Every sprite of the atlas, across its pages.
    public var spriteNames: [String] { pages.flatMap { $0.map.names } }

    public var rotatedCount: Int { count(\.rotated) }
    public var trimmedCount: Int { count(\.trimmed) }

    private func count(_ isCounted: (Frame) -> Bool) -> Int {
      pages.reduce(0) { $0 + $1.map.entries.filter { isCounted($0.frame) }.count }
    }

    /// Bytes the pages take once decoded.
    public var decodedBytes: Int { pages.reduce(0) { $0 + $1.map.meta.size.area * 4 } }

    /// Fraction of all pages covered by sprites, for reporting.
    public var coverage: Double {
      let area = pages.reduce(0) { $0 + $1.map.meta.size.area }
      return area == 0 ? 0 : Double(pages.reduce(0) { $0 + $1.coveredArea }) / Double(area)
    }
  }

  public struct AtlasPacker {
    private struct Sprite {
      var name: String
      /// The size of the artist's drawing.
      var sourceSize: PixelSize
      /// The part of the drawing that goes on the page: all of it, unless
      /// trimmed.
      var part: PixelRect
      /// The pixels of `part`.
      var image: RGBAImage

      init(name: String, drawing: RGBAImage, trim: Bool) throws {
        self.name = name
        sourceSize = drawing.size
        let whole = PixelRect(x: 0, y: 0, w: drawing.width, h: drawing.height)
        part = trim ? drawing.visiblePart() : whole
        image = part == whole ? drawing : try drawing.cropped(to: part)
      }
    }

    public var options: PackOptions

    public init(options: PackOptions = PackOptions()) {
      self.options = options
    }

    /// Packs every sprite under `sourcesDirectory` into as few pages as the
    /// placement finds, within `PackOptions.maxPages`.
    public func pack(sourcesDirectory: URL, atlasName: String) throws -> PackResult {
      guard options.padding >= 2 * options.extrude else {
        throw ContractError(
          "",
          """
          padding \(options.padding) is too small for extrude \(options.extrude): \
          neighbouring sprites would overwrite each other's extruded edges. \
          Use padding >= \(2 * options.extrude).
          """)
      }
      guard options.border >= options.extrude else {
        throw ContractError(
          "",
          "border \(options.border) is smaller than extrude \(options.extrude), "
            + "so edge sprites would extrude off the page")
      }
      if let maxPages = options.maxPages, maxPages < 1 {
        throw ContractError("", "an atlas has at least one page, got --max-pages \(maxPages)")
      }

      let sources = try SourceDigest.sources(in: sourcesDirectory)
      guard !sources.isEmpty else {
        throw ContractError(
          sourcesDirectory.path, "contains no sprite files to pack")
      }

      // Loaded in sorted-name order so the run is reproducible from the first
      // step; `PageSearch` chooses the placement orders.
      var sprites: [Sprite] = []
      sprites.reserveCapacity(sources.count)
      for source in sources {
        let image = try RGBAImage.load(contentsOf: source.url)
        guard image.width > 0, image.height > 0 else {
          throw ContractError(source.url.lastPathComponent, "has a zero dimension")
        }
        sprites.append(try Sprite(name: source.name, drawing: image, trim: options.trim))
      }

      let layouts = try PageSearch(
        sprites: sprites.map { .init(name: $0.name, size: $0.image.size) }, options: options
      ).pages()

      // One digest over all the artwork, on every page: `verify` tells pages of
      // one run from pages of two by it.
      let digest = try SourceDigest.compute(for: sources, in: sourcesDirectory)
      let pages = layouts.enumerated().map { offset, layout in
        draw(layout, sprites: sprites, atlasName: atlasName, pageIndex: offset + 1, digest: digest)
      }
      return PackResult(pages: pages)
    }

    private func draw(
      _ layout: PageLayout, sprites: [Sprite], atlasName: String, pageIndex: Int, digest: String
    ) -> PackedPage {
      var page = RGBAImage(width: layout.size.w, height: layout.size.h)
      var entries: [AtlasMap.Entry] = []
      var coveredArea = 0
      for (index, sprite) in sprites.enumerated() {
        guard let placement = layout.placements[index] else { continue }
        let rect = placement.rect
        let image = placement.rotated ? sprite.image.rotatedClockwise() : sprite.image
        page.blit(image, x: rect.x, y: rect.y)
        page.extrude(rect: rect, by: options.extrude)
        coveredArea += rect.w * rect.h
        entries.append(
          AtlasMap.Entry(
            name: sprite.name,
            producerName: sprite.name,
            frame: Frame(
              frame: PixelRect(x: rect.x, y: rect.y, w: sprite.part.w, h: sprite.part.h),
              rotated: placement.rotated,
              trimmed: sprite.image.size != sprite.sourceSize,
              spriteSourceSize: sprite.part,
              sourceSize: sprite.sourceSize)))
      }
      let compression = options.compression
      let meta = Meta(
        app: ContractVersion.writerName,
        version: compression.contractVersion,
        image: AtlasLayout.pageFilename(
          atlas: atlasName, page: pageIndex, compression: compression),
        format: compression.format.rawValue,
        size: layout.size,
        scale: "1",
        modaal: ModaalMeta(
          premultiplied: true,
          colorSpace: "sRGB",
          sourceDigest: digest,
          page: pageIndex,
          atlas: atlasName))
      return PackedPage(
        map: AtlasMap(entries: entries, meta: meta), image: page, coveredArea: coveredArea)
    }
  }

  extension RGBAImage {
    /// The image without its transparent margin.
    ///
    /// One transparent pixel stays on each side that has one. Linear filtering
    /// blends the outermost visible pixels with it when a sprite is scaled or
    /// turned, so the edge comes out as soft as that of the whole drawing.
    fileprivate func visiblePart() -> PixelRect {
      let visible = opaqueBounds(alphaThreshold: 1)
      guard visible.w > 0 else { return PixelRect(x: 0, y: 0, w: 1, h: 1) }
      let x = max(visible.x - 1, 0)
      let y = max(visible.y - 1, 0)
      return PixelRect(
        x: x, y: y, w: min(visible.maxX + 1, width) - x, h: min(visible.maxY + 1, height) - y)
    }
  }

#endif
