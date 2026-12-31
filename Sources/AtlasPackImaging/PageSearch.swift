// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import Foundation

  /// One page of an atlas: where each sprite goes, by its index, and the size.
  struct PageLayout {
    var placements: [Int: Placement]
    var size: PixelSize
  }

  /// Finds the pages for a set of sprites: sizes in, places out, no pixels.
  ///
  /// No rule finds the smallest page directly, so this tries many layouts and
  /// keeps the smallest: every fit rule, with the sprites in every order, over a
  /// range of page widths, and with `PackOptions.rotate` all of that a second
  /// time with sprites turned where they fit better. All of it is a function of
  /// the sizes and names, so the search does not cost determinism.
  struct PageSearch {
    struct Sprite {
      var name: String
      var size: PixelSize
    }

    /// Large sprites first; what "large" means is worth trying more than one
    /// way.
    private enum Order: CaseIterable {
      case area, longestSide, height, width
    }

    private let sprites: [Sprite]
    private let options: PackOptions
    /// The side of the squares in which the page's format stores pixels. Every
    /// sprite starts at the corner of one, with its extrusion, so a square never
    /// holds the pixels of two.
    private let block: Int
    /// Where the first sprite starts, in from the page's edge.
    private let margin: Int
    /// The side of the area a page has for sprites with their padding.
    private let usable: Int
    /// The sprites' indices in each order.
    private let orders: [[Int]]

    init(sprites: [Sprite], options: PackOptions) throws {
      self.sprites = sprites
      self.options = options
      block = options.compression.format.blockSide
      margin = options.extrude + (options.border - options.extrude).rounded(upTo: block)
      usable = (options.maxPageDimension - margin - options.border) / block * block
      orders = Order.allCases.map { Self.sorted(sprites, by: $0) }

      // Every sprite fits an empty page after this, so each page takes at least
      // one and the pages come to an end.
      let largestSide = usable - options.padding
      if let large = sprites.first(where: { max($0.size.w, $0.size.h) > largestSide }) {
        let page = PixelSize(w: options.maxPageDimension, h: options.maxPageDimension)
        throw ContractError(
          "",
          """
          '\(large.name)' is \(large.size.description), which cannot fit a \
          \(page.description) page: with a \(options.border)px border and \
          \(options.padding)px padding a sprite can be \(largestSide)px on a side. \
          Resize the artwork or raise --max-size.
          """)
      }
    }

    /// The pages of the atlas, or an error when it takes more than it may.
    func pages() throws -> [PageLayout] {
      var pages = pages(rotating: options.rotate)
      if options.rotate, pages.count > 1 {
        // A first page filled better can leave the next ones a worse rest.
        // Turning sprites must not make an atlas larger.
        let flat = self.pages(rotating: false)
        func size(_ pages: [PageLayout]) -> (Int, Int) {
          (pages.count, pages.reduce(0) { $0 + $1.size.area })
        }
        if size(flat) <= size(pages) { pages = flat }
      }
      if let maxPages = options.maxPages, pages.count > maxPages {
        throw overflow(leaving: Set(pages[maxPages...].flatMap(\.placements.keys)))
      }
      return pages
    }

    /// Fills pages of the largest size until the rest fits one, and cuts every
    /// page to the smallest size that holds its sprites.
    private func pages(rotating: Bool) -> [PageLayout] {
      var pages: [PageLayout] = []
      var rest = Set(sprites.indices)
      while !rest.isEmpty {
        if let last = smallestPage(for: rest, rotating: rotating) {
          pages.append(last)
          break
        }
        let filled = fullestPage(from: rest, rotating: rotating)
        rest.subtract(filled.placements.keys)
        pages.append(
          smallestPage(for: Set(filled.placements.keys), rotating: rotating) ?? filled)
      }
      return pages
    }

    // MARK: - One page

    /// The page of the smallest area that holds all of `set`, or nil when one
    /// page cannot.
    private func smallestPage(for set: Set<Int>, rotating: Bool) -> PageLayout? {
      let slots = set.map { slot(of: $0) }
      let area = slots.reduce(0) { $0 + $1.area }
      guard area <= usable * usable else { return nil }
      return best(of: attempts(for: set, rotating: rotating)) { attempt in
        // The narrowest page that takes every sprite, on its side if it may be.
        let widest = slots.map { attempt.rotating ? min($0.w, $0.h) : $0.w }.max() ?? 1
        var smallest: PageLayout?
        for width in widths(area: area, widest: widest) {
          let placements = place(attempt, width: width, stopsAtFirstMiss: true)
          guard placements.count == attempt.order.count else { continue }
          let page = layout(of: placements)
          if page.size.area < smallest?.size.area ?? .max { smallest = page }
        }
        return smallest.map { ($0, $0.size.area) }
      }
    }

    /// A page of the largest size with as many pixels of sprites from `set` as
    /// a layout finds place for.
    private func fullestPage(from set: Set<Int>, rotating: Bool) -> PageLayout {
      let placements = best(of: attempts(for: set, rotating: rotating)) { attempt in
        let placements = place(attempt, width: usable, stopsAtFirstMiss: false)
        return (placements, -placements.keys.reduce(0) { $0 + sprites[$1].size.area })
      }
      return layout(of: placements ?? [:])
    }

    /// One way to lay out a page.
    private struct Attempt {
      var order: [Int]
      var rule: MaxRectsPacker.Rule
      var rotating: Bool
    }

    private func attempts(for set: Set<Int>, rotating: Bool) -> [Attempt] {
      let orders = orders.map { $0.filter(set.contains) }
      return (rotating ? [false, true] : [false]).flatMap { rotating in
        orders.flatMap { order in
          MaxRectsPacker.Rule.allCases.map { Attempt(order: order, rule: $0, rotating: rotating) }
        }
      }
    }

    /// The outcome with the lowest cost, of the earliest attempt that has it.
    private func best<Outcome>(
      of attempts: [Attempt], _ outcome: (Attempt) -> (Outcome, cost: Int)?
    ) -> Outcome? {
      var best: (outcome: Outcome, cost: Int)?
      for attempt in attempts {
        guard let (found, cost) = outcome(attempt), cost < best?.cost ?? .max else { continue }
        best = (found, cost)
      }
      return best?.outcome
    }

    /// Page widths to try, from narrow to wide: around the side of a square of
    /// the sprites' area, which is where the good ones are, and the two ends.
    private func widths(area: Int, widest: Int) -> [Int] {
      let square = min(max(widest, Int(Double(area).squareRoot().rounded(.up))), usable)
      var widths: Set<Int> = [widest, square, usable]
      var wider = square
      while wider < usable {
        widths.insert(wider)
        wider = max(wider + 1, wider * 11 / 10)
      }
      var narrower = square
      while narrower > max(widest, square / 3) {
        widths.insert(narrower)
        narrower = narrower * 10 / 11
      }
      return widths.sorted()
    }

    // MARK: - Places

    /// Places the sprites one by one on a page of `width` and the full height,
    /// leaving out those that find no place.
    private func place(
      _ attempt: Attempt, width: Int, stopsAtFirstMiss: Bool
    ) -> [Int: Placement] {
      var packer = MaxRectsPacker(width: width, height: usable, rule: attempt.rule)
      var placements: [Int: Placement] = [:]
      placements.reserveCapacity(attempt.order.count)
      for index in attempt.order {
        let slot = slot(of: index)
        guard
          var place = packer.insert(width: slot.w, height: slot.h, rotating: attempt.rotating)
        else {
          if stopsAtFirstMiss { break }
          continue
        }
        // The sprite in the corner of its slot, without the gutter.
        let size = sprites[index].size
        place.rect.x += margin
        place.rect.y += margin
        place.rect.w = place.rotated ? size.h : size.w
        place.rect.h = place.rotated ? size.w : size.h
        placements[index] = place
      }
      return placements
    }

    /// What a sprite takes of the page: the gutter is reserved with it, so
    /// neighbours keep their distance without the packer knowing of padding.
    private func slot(of index: Int) -> PixelSize {
      let size = sprites[index].size
      return PixelSize(
        w: (size.w + options.padding).rounded(upTo: block),
        h: (size.h + options.padding).rounded(upTo: block))
    }

    private func layout(of placements: [Int: Placement]) -> PageLayout {
      let right = placements.values.map(\.rect.maxX).max() ?? 0
      let bottom = placements.values.map(\.rect.maxY).max() ?? 0
      return PageLayout(
        placements: placements,
        size: PixelSize(w: side(right + options.border), h: side(bottom + options.border)))
    }

    /// Rounded up to `sizeMultiple`, but never past the ceiling the page was
    /// packed under, which need not be a multiple itself.
    private func side(_ length: Int) -> Int {
      min(length.rounded(upTo: max(options.sizeMultiple, 1)), options.maxPageDimension)
    }

    private static func sorted(_ sprites: [Sprite], by order: Order) -> [Int] {
      func key(_ size: PixelSize) -> (Int, Int, Int) {
        switch order {
        case .area: return (size.area, size.h, size.w)
        case .longestSide: return (max(size.w, size.h), min(size.w, size.h), size.h)
        case .height: return (size.h, size.w, 0)
        case .width: return (size.w, size.h, 0)
        }
      }
      return sprites.indices.sorted { lhs, rhs in
        let left = key(sprites[lhs].size)
        let right = key(sprites[rhs].size)
        return left == right ? sprites[lhs].name < sprites[rhs].name : left > right
      }
    }

    private func overflow(leaving rest: Set<Int>) -> ContractError {
      let maxPages = options.maxPages ?? 1
      let side = options.maxPageDimension
      let first = orders[0].first(where: rest.contains).map { sprites[$0] }
      let names = rest.map { sprites[$0].name }.sorted()
      return ContractError(
        "",
        """
        '\(first?.name ?? "")' (\(first?.size.description ?? "")) does not fit: \
        \(sprites.count - rest.count) of \(sprites.count) sprites filled \
        \(maxPages == 1 ? "a \(side)×\(side) page" : "\(maxPages) pages of \(side)×\(side)"), \
        and --max-pages allows no more. Split this atlas — group the sprites by what \
        loads together and pack each group separately — or raise --max-pages. \
        Still to place: \(names.prefix(8).joined(separator: ", "))\(names.count > 8 ? ", …" : "").
        """)
    }
  }

  extension Int {
    /// The smallest multiple of `step` that is not below this number.
    fileprivate func rounded(upTo step: Int) -> Int { (self + step - 1) / step * step }
  }

#endif
