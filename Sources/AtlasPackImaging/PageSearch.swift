// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import Foundation

  /// One page of an atlas: where each sprite goes, by its index, and the size.
  struct PageLayout {
    var placements: [Int: PixelRect]
    var size: PixelSize
  }

  /// Finds the pages for a set of sprites: sizes in, places out, no pixels.
  ///
  /// No rule finds the smallest page directly, so this tries many layouts and
  /// keeps the smallest: every fit rule, with the sprites in every order, over a
  /// range of page widths. All of it is a function of the sizes and names, so
  /// the search does not cost determinism.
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
    /// The side of the area a page has for sprites with their padding.
    private let usable: Int
    /// The sprites' indices in each order.
    private let orders: [[Int]]

    init(sprites: [Sprite], options: PackOptions) throws {
      self.sprites = sprites
      self.options = options
      usable = options.maxPageDimension - 2 * options.border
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

    /// Fills pages of the largest size until the rest fits one, and cuts every
    /// page to the smallest size that holds its sprites.
    func pages() throws -> [PageLayout] {
      var pages: [PageLayout] = []
      var rest = Set(sprites.indices)
      while !rest.isEmpty {
        if let last = smallestPage(for: rest) {
          pages.append(last)
          break
        }
        let filled = fullestPage(from: rest)
        rest.subtract(filled.placements.keys)
        if let maxPages = options.maxPages, pages.count + 1 >= maxPages {
          throw overflow(leaving: rest)
        }
        pages.append(smallestPage(for: Set(filled.placements.keys)) ?? filled)
      }
      return pages
    }

    // MARK: - One page

    /// The page of the smallest area that holds all of `set`, or nil when one
    /// page cannot.
    private func smallestPage(for set: Set<Int>) -> PageLayout? {
      let slots = set.map { slot(of: $0) }
      let area = slots.reduce(0) { $0 + $1.area }
      guard area <= usable * usable, let widest = slots.map(\.w).max() else { return nil }
      let widths = widths(area: area, widest: widest)

      var best: PageLayout?
      forEachOrderAndRule(of: set) { order, rule in
        for width in widths {
          let placements = place(order, width: width, rule: rule, stopsAtFirstMiss: true)
          guard placements.count == order.count else { continue }
          let page = layout(of: placements)
          if page.size.area < best?.size.area ?? .max { best = page }
        }
      }
      return best
    }

    /// A page of the largest size with as many pixels of sprites from `set` as
    /// a layout finds place for.
    private func fullestPage(from set: Set<Int>) -> PageLayout {
      var best: [Int: PixelRect] = [:]
      var bestArea = 0
      forEachOrderAndRule(of: set) { order, rule in
        let placements = place(order, width: usable, rule: rule, stopsAtFirstMiss: false)
        let area = placements.keys.reduce(0) { $0 + sprites[$1].size.area }
        if area > bestArea {
          best = placements
          bestArea = area
        }
      }
      return layout(of: best)
    }

    private func forEachOrderAndRule(
      of set: Set<Int>, _ body: ([Int], MaxRectsPacker.Rule) -> Void
    ) {
      for order in orders {
        let sprites = order.filter(set.contains)
        for rule in MaxRectsPacker.Rule.allCases { body(sprites, rule) }
      }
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
      _ order: [Int], width: Int, rule: MaxRectsPacker.Rule, stopsAtFirstMiss: Bool
    ) -> [Int: PixelRect] {
      var packer = MaxRectsPacker(width: width, height: usable, rule: rule)
      var placements: [Int: PixelRect] = [:]
      placements.reserveCapacity(order.count)
      for index in order {
        let slot = slot(of: index)
        guard let place = packer.insert(width: slot.w, height: slot.h) else {
          if stopsAtFirstMiss { break }
          continue
        }
        let size = sprites[index].size
        placements[index] = PixelRect(
          x: place.x + options.border, y: place.y + options.border, w: size.w, h: size.h)
      }
      return placements
    }

    /// What a sprite takes of the page: the gutter is reserved with it, so
    /// neighbours keep their distance without the packer knowing of padding.
    private func slot(of index: Int) -> PixelSize {
      let size = sprites[index].size
      return PixelSize(w: size.w + options.padding, h: size.h + options.padding)
    }

    private func layout(of placements: [Int: PixelRect]) -> PageLayout {
      let right = placements.values.map(\.maxX).max() ?? 0
      let bottom = placements.values.map(\.maxY).max() ?? 0
      return PageLayout(
        placements: placements,
        size: PixelSize(w: side(right + options.border), h: side(bottom + options.border)))
    }

    /// Rounded up to `sizeMultiple`, but never past the ceiling the page was
    /// packed under, which need not be a multiple itself.
    private func side(_ length: Int) -> Int {
      let multiple = max(options.sizeMultiple, 1)
      return min((length + multiple - 1) / multiple * multiple, options.maxPageDimension)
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

#endif
