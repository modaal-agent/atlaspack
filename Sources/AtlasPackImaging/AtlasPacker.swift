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

    /// Bytes the pages take once decoded.
    public var decodedBytes: Int { pages.reduce(0) { $0 + $1.map.meta.size.area * 4 } }

    /// Fraction of all pages covered by sprites, for reporting.
    public var coverage: Double {
      let area = pages.reduce(0) { $0 + $1.map.meta.size.area }
      return area == 0 ? 0 : Double(pages.reduce(0) { $0 + $1.coveredArea }) / Double(area)
    }
  }

  public struct AtlasPacker {
    private typealias Sprite = (name: String, image: RGBAImage)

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
      var images: [Sprite] = []
      images.reserveCapacity(sources.count)
      for source in sources {
        let image = try RGBAImage.load(contentsOf: source.url)
        guard image.width > 0, image.height > 0 else {
          throw ContractError(source.url.lastPathComponent, "has a zero dimension")
        }
        images.append((source.name, image))
      }

      let layouts = try PageSearch(
        sprites: images.map { .init(name: $0.name, size: $0.image.size) }, options: options
      ).pages()

      // One digest over all the artwork, on every page: `verify` tells pages of
      // one run from pages of two by it.
      let digest = try SourceDigest.compute(for: sources)
      let pages = layouts.enumerated().map { offset, layout in
        draw(layout, images: images, atlasName: atlasName, pageIndex: offset + 1, digest: digest)
      }
      return PackResult(pages: pages)
    }

    private func draw(
      _ layout: PageLayout, images: [Sprite], atlasName: String, pageIndex: Int, digest: String
    ) -> PackedPage {
      var page = RGBAImage(width: layout.size.w, height: layout.size.h)
      var entries: [AtlasMap.Entry] = []
      var coveredArea = 0
      for index in images.indices {
        guard let rect = layout.placements[index] else { continue }
        page.blit(images[index].image, x: rect.x, y: rect.y)
        page.extrude(rect: rect, by: options.extrude)
        coveredArea += rect.w * rect.h
        entries.append(
          AtlasMap.Entry(
            name: images[index].name,
            producerName: images[index].name,
            frame: Frame(frame: rect)))
      }
      let meta = Meta(
        app: ContractVersion.writerName,
        version: ContractVersion.current,
        image: AtlasLayout.pageFilename(atlas: atlasName, page: pageIndex),
        format: "RGBA8888",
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

#endif
