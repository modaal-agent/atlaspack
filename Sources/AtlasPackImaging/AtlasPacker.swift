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

    public init() {}
  }

  public struct PackResult: Sendable {
    public var map: AtlasMap
    public var page: RGBAImage
    /// Fraction of the page covered by sprites, for reporting.
    public var coverage: Double
  }

  public struct AtlasPacker {
    public var options: PackOptions

    public init(options: PackOptions = PackOptions()) {
      self.options = options
    }

    public func pack(
      sourcesDirectory: URL,
      atlasName: String,
      pageIndex: Int = 1,
      pageFilename: String? = nil
    ) throws -> PackResult {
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

      let sources = try SourceDigest.sources(in: sourcesDirectory)
      guard !sources.isEmpty else {
        throw ContractError(
          sourcesDirectory.path, "contains no sprite files to pack")
      }

      // Loaded in sorted-name order so the run is reproducible from the first
      // step; placement order is chosen separately, below.
      var images: [(name: String, image: RGBAImage)] = []
      images.reserveCapacity(sources.count)
      for source in sources {
        let image = try RGBAImage.load(contentsOf: source.url)
        guard image.width > 0, image.height > 0 else {
          throw ContractError(source.url.lastPathComponent, "has a zero dimension")
        }
        images.append((source.name, image))
      }

      // Placement order is largest-first, which packs far tighter than
      // name order; every tie breaks on name, so the result is still
      // reproducible byte for byte.
      let order = images.indices.sorted { lhs, rhs in
        let a = images[lhs]
        let b = images[rhs]
        let areaA = a.image.width * a.image.height
        let areaB = b.image.width * b.image.height
        if areaA != areaB { return areaA > areaB }
        if a.image.height != b.image.height { return a.image.height > b.image.height }
        if a.image.width != b.image.width { return a.image.width > b.image.width }
        return a.name < b.name
      }

      let usable = options.maxPageDimension - 2 * options.border
      for index in order {
        let image = images[index].image
        if image.width > usable || image.height > usable {
          throw ContractError(
            "",
            """
            '\(images[index].name)' is \(image.width)×\(image.height), which cannot \
            fit a \(options.maxPageDimension)×\(options.maxPageDimension) page with \
            a \(options.border)px border. Resize the artwork or raise --max-size.
            """)
        }
      }

      // Packing into the full bin and shrinking to the result gives whatever
      // aspect ratio the heuristic happened to walk into — on small atlases
      // that was a wide strip at 50% coverage. Trying a range of widths and
      // keeping the smallest *area* that fits costs a few milliseconds and is
      // the difference between a page that is mostly sprites and one that is
      // mostly nothing. The candidate list is a pure function of the inputs, so
      // the search does not cost determinism.
      var best: (placements: [Int: PixelRect], width: Int, height: Int)?
      for candidateWidth in candidateWidths(for: images, order: order, usable: usable) {
        let attempt = place(
          images: images, order: order, width: candidateWidth, height: usable)
        guard attempt.unplaced.isEmpty else { continue }

        var usedWidth = 0
        var usedHeight = 0
        for rect in attempt.placements.values {
          usedWidth = max(usedWidth, rect.maxX + options.border)
          usedHeight = max(usedHeight, rect.maxY + options.border)
        }
        // Rounding must never push a page past the ceiling it was packed
        // under, which it can when --max-size is not itself a multiple of 4.
        let width = min(roundUp(usedWidth, to: options.sizeMultiple), options.maxPageDimension)
        let height = min(
          roundUp(usedHeight, to: options.sizeMultiple), options.maxPageDimension)

        if let current = best {
          let area = width * height
          let currentArea = current.width * current.height
          // Ties break on the more compact aspect ratio, then on width, so the
          // choice never depends on iteration order.
          if area < currentArea
            || (area == currentArea
              && max(width, height) < max(current.width, current.height))
            || (area == currentArea
              && max(width, height) == max(current.width, current.height)
              && width < current.width)
          {
            best = (attempt.placements, width, height)
          }
        } else {
          best = (attempt.placements, width, height)
        }
      }

      guard let chosen = best else {
        // Report against the largest page we tried, since that is the one whose
        // failure actually means the atlas is too big.
        let attempt = place(images: images, order: order, width: usable, height: usable)
        let first = attempt.unplaced.first.map { images[$0] }
        let firstDescription =
          first.map { "'\($0.name)' (\($0.image.width)×\($0.image.height)) does not fit: " }
          ?? ""
        throw ContractError(
          "",
          """
          \(firstDescription)\(attempt.placements.count) of \(images.count) sprites \
          filled a \(options.maxPageDimension)×\(options.maxPageDimension) page. \
          Split this atlas — group the sprites by what loads together and pack \
          each group separately, which is the grouping that matters at runtime \
          anyway. Still to place: \
          \(attempt.unplaced.map { images[$0].name }.sorted().prefix(8)
            .joined(separator: ", "))\(attempt.unplaced.count > 8 ? ", …" : "").
          """)
      }

      let placements = chosen.placements
      let pageWidth = chosen.width
      let pageHeight = chosen.height

      var page = RGBAImage(width: pageWidth, height: pageHeight)
      var entries: [AtlasMap.Entry] = []
      var coveredArea = 0
      for index in images.indices {
        guard let rect = placements[index] else { continue }
        page.blit(images[index].image, x: rect.x, y: rect.y)
        page.extrude(rect: rect, by: options.extrude)
        coveredArea += rect.w * rect.h
        entries.append(
          AtlasMap.Entry(
            name: images[index].name,
            producerName: images[index].name,
            frame: Frame(frame: rect)))
      }

      let digest = try SourceDigest.compute(for: sources)
      let image = pageFilename ?? AtlasLayout.pageFilename(atlas: atlasName, page: pageIndex)
      let meta = Meta(
        app: ContractVersion.writerName,
        version: ContractVersion.current,
        image: image,
        format: "RGBA8888",
        size: PixelSize(w: pageWidth, h: pageHeight),
        scale: "1",
        modaal: ModaalMeta(
          premultiplied: true,
          colorSpace: "sRGB",
          sourceDigest: digest,
          page: pageIndex,
          atlas: atlasName))

      return PackResult(
        map: AtlasMap(entries: entries, meta: meta),
        page: page,
        coverage: Double(coveredArea) / Double(pageWidth * pageHeight))
    }

    /// Runs MaxRects at one candidate page size.
    ///
    /// Keeps going after the first sprite that does not fit, rather than
    /// bailing: when nothing works, the error needs to say how many *did* fit
    /// and which ones are left, and that is only knowable by finishing.
    private func place(
      images: [(name: String, image: RGBAImage)],
      order: [Int],
      width: Int,
      height: Int
    ) -> (placements: [Int: PixelRect], unplaced: [Int]) {
      var packer = MaxRectsPacker(width: width, height: height)
      var placements: [Int: PixelRect] = [:]
      var unplaced: [Int] = []
      placements.reserveCapacity(order.count)
      for index in order {
        let image = images[index].image
        // The gutter is reserved with the sprite, so neighbours keep their
        // distance without the packer knowing about padding.
        guard
          let slot = packer.insert(
            width: image.width + options.padding,
            height: image.height + options.padding)
        else {
          unplaced.append(index)
          continue
        }
        placements[index] = PixelRect(
          x: slot.x + options.border, y: slot.y + options.border,
          w: image.width, h: image.height)
      }
      return (placements, unplaced)
    }

    /// Widths to try, smallest first: from the narrowest page that could hold
    /// the widest sprite, growing geometrically to the ceiling.
    private func candidateWidths(
      for images: [(name: String, image: RGBAImage)],
      order: [Int],
      usable: Int
    ) -> [Int] {
      var totalArea = 0
      var widest = 1
      for index in order {
        let image = images[index].image
        totalArea += (image.width + options.padding) * (image.height + options.padding)
        widest = max(widest, image.width + options.padding)
      }

      var widths: Set<Int> = [usable]
      // A square page is the smallest-perimeter shape for a given area, so the
      // area's square root is where good answers cluster.
      let ideal = Int(Double(totalArea).squareRoot().rounded(.up))
      var width = max(widest, min(ideal, usable))
      while width < usable {
        widths.insert(width)
        width = max(width + 1, width * 5 / 4)
      }
      // And a few narrower than ideal, in case a tall page packs tighter.
      var narrow = max(widest, min(ideal, usable))
      for _ in 0..<3 {
        narrow = max(widest, narrow * 4 / 5)
        widths.insert(narrow)
      }
      return widths.filter { $0 >= widest && $0 <= usable }.sorted()
    }

    private func roundUp(_ value: Int, to multiple: Int) -> Int {
      guard multiple > 1 else { return value }
      let remainder = value % multiple
      return remainder == 0 ? value : value + (multiple - remainder)
    }
  }

#endif
