// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import Foundation

  /// Where a sprite lies on its page.
  struct Placement: Equatable, Sendable {
    /// The pixels it covers there.
    var rect: PixelRect
    /// Whether it lies a quarter turn clockwise, so `rect` is as wide as the
    /// sprite is high.
    var rotated: Bool
  }

  /// Places the sprites of one page with the MaxRects method.
  ///
  /// It keeps the largest free rectangles of the page, which overlap, and puts
  /// each sprite into the corner of the one its rule scores best. The method and
  /// the rules are those of Jukka Jylänki's survey "A Thousand Ways to Pack the
  /// Bin" (2010).
  ///
  /// Every comparison breaks ties down to position, so the same inputs always
  /// produce the same page. Determinism is a contract requirement: it is what
  /// makes committed artifacts reviewable in a diff.
  struct MaxRectsPacker {
    /// Which free rectangle a sprite goes into. No rule is best for all
    /// artwork, so `PageSearch` tries them all.
    enum Rule: CaseIterable {
      /// The smaller of the two leftovers, across and down, is smallest.
      case shortSide
      /// The larger of the two leftovers is smallest.
      case longSide
      /// The rectangle leaves the least area.
      case area
      /// The sprite ends highest on the page.
      case top
    }

    private var freeRects: [PixelRect]
    private let rule: Rule

    init(width: Int, height: Int, rule: Rule) {
      freeRects = [PixelRect(x: 0, y: 0, w: width, h: height)]
      self.rule = rule
    }

    /// Places a sprite of this size, or returns nil when the page has no room for
    /// it. With `rotating` it may also be turned, where that scores better.
    mutating func insert(width: Int, height: Int, rotating: Bool) -> Placement? {
      var best: (score: (Int, Int, Int, Int), placement: Placement)?
      func consider(_ free: PixelRect, _ width: Int, _ height: Int, rotated: Bool) {
        guard free.w >= width, free.h >= height else { return }
        let score = score(free, width: width, height: height)
        if let best, best.score <= score { return }
        let rect = PixelRect(x: free.x, y: free.y, w: width, h: height)
        best = (score, Placement(rect: rect, rotated: rotated))
      }
      for free in freeRects {
        consider(free, width, height, rotated: false)
        if rotating, width != height { consider(free, height, width, rotated: true) }
      }
      guard let placement = best?.placement else { return nil }
      take(placement.rect)
      return placement
    }

    /// Lower is better; the position last. What still ties goes to the free
    /// rectangle found first, unturned first.
    private func score(_ free: PixelRect, width: Int, height: Int) -> (Int, Int, Int, Int) {
      let short = min(free.w - width, free.h - height)
      let long = max(free.w - width, free.h - height)
      switch rule {
      case .shortSide: return (short, long, free.y, free.x)
      case .longSide: return (long, short, free.y, free.x)
      case .area: return (free.w * free.h - width * height, short, free.y, free.x)
      case .top: return (free.y + height, free.x, free.y, free.x)
      }
    }

    /// Takes a placed rectangle out of the free ones: each it overlaps is
    /// replaced by what is left of it on the four sides.
    private mutating func take(_ used: PixelRect) {
      var kept: [PixelRect] = []
      var cut: [PixelRect] = []
      kept.reserveCapacity(freeRects.count + 4)
      for free in freeRects {
        guard used.intersectionArea(with: free) > 0 else {
          kept.append(free)
          continue
        }
        if used.x > free.x {
          cut.append(PixelRect(x: free.x, y: free.y, w: used.x - free.x, h: free.h))
        }
        if used.maxX < free.maxX {
          cut.append(PixelRect(x: used.maxX, y: free.y, w: free.maxX - used.maxX, h: free.h))
        }
        if used.y > free.y {
          cut.append(PixelRect(x: free.x, y: free.y, w: free.w, h: used.y - free.y))
        }
        if used.maxY < free.maxY {
          cut.append(PixelRect(x: free.x, y: used.maxY, w: free.w, h: free.maxY - used.maxY))
        }
      }
      // A rectangle inside another adds nothing. Only the new ones can be: the
      // kept ones held none of each other before, and a new one is smaller than
      // the one it was cut from.
      for (index, rect) in cut.enumerated() {
        let isInsideAnotherCut = cut.enumerated().contains { other, larger in
          other != index && larger.contains(rect) && (other < index || rect != larger)
        }
        if !isInsideAnotherCut, !kept.contains(where: { $0.contains(rect) }) {
          kept.append(rect)
        }
      }
      freeRects = kept
    }
  }

  extension PixelRect {
    fileprivate func contains(_ inner: PixelRect) -> Bool {
      inner.x >= x && inner.y >= y && inner.maxX <= maxX && inner.maxY <= maxY
    }
  }

#endif
