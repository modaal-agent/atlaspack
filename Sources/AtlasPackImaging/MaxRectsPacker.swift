// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import Foundation

  /// MaxRects with the Best-Short-Side-Fit heuristic, no rotation.
  ///
  /// `pack` writes flat, unrotated, untrimmed, single-page atlases — the
  /// loader and `verify` consume the full contract, but our own packer produces
  /// its simplest corner. That asymmetry is what keeps this file short enough to
  /// own; a project that outgrows it changes a checkbox in TexturePacker rather
  /// than migrating anything.
  ///
  /// Every comparison here breaks ties all the way down to position, so the same
  /// inputs always produce the same page. Determinism is a contract requirement,
  /// not a nicety: it is what makes committed artifacts reviewable in a diff.
  struct MaxRectsPacker {
    private var freeRects: [PixelRect]
    let binWidth: Int
    let binHeight: Int

    init(width: Int, height: Int) {
      binWidth = width
      binHeight = height
      freeRects = [PixelRect(x: 0, y: 0, w: width, h: height)]
    }

    mutating func insert(width: Int, height: Int) -> PixelRect? {
      guard let choice = bestFreeRect(width: width, height: height) else { return nil }
      let placement = PixelRect(x: choice.x, y: choice.y, w: width, h: height)

      var index = 0
      var count = freeRects.count
      while index < count {
        if split(freeRects[index], by: placement) {
          freeRects.remove(at: index)
          count -= 1
        } else {
          index += 1
        }
      }
      pruneContainedRects()
      return placement
    }

    /// Best short-side fit, ties broken by long-side fit and then by position,
    /// which also biases placement toward the top-left and keeps the used area
    /// compact in an otherwise huge bin.
    private func bestFreeRect(width: Int, height: Int) -> PixelRect? {
      var best: PixelRect?
      var bestShort = Int.max
      var bestLong = Int.max

      for free in freeRects {
        guard free.w >= width, free.h >= height else { continue }
        let leftoverX = free.w - width
        let leftoverY = free.h - height
        let short = min(leftoverX, leftoverY)
        let long = max(leftoverX, leftoverY)

        let better: Bool
        if short != bestShort {
          better = short < bestShort
        } else if long != bestLong {
          better = long < bestLong
        } else if let current = best, free.y != current.y {
          better = free.y < current.y
        } else if let current = best {
          better = free.x < current.x
        } else {
          better = true
        }

        if better {
          best = free
          bestShort = short
          bestLong = long
        }
      }
      return best
    }

    /// Splits `free` around `used`, appending the remaining strips.
    /// Returns whether `free` was consumed.
    private mutating func split(_ free: PixelRect, by used: PixelRect) -> Bool {
      guard used.intersectionArea(with: free) > 0 else { return false }

      if used.x > free.x {
        freeRects.append(PixelRect(x: free.x, y: free.y, w: used.x - free.x, h: free.h))
      }
      if used.maxX < free.maxX {
        freeRects.append(
          PixelRect(x: used.maxX, y: free.y, w: free.maxX - used.maxX, h: free.h))
      }
      if used.y > free.y {
        freeRects.append(PixelRect(x: free.x, y: free.y, w: free.w, h: used.y - free.y))
      }
      if used.maxY < free.maxY {
        freeRects.append(
          PixelRect(x: free.x, y: used.maxY, w: free.w, h: free.maxY - used.maxY))
      }
      return true
    }

    /// Drops free rects wholly inside another, which is what keeps the list
    /// from growing without bound.
    private mutating func pruneContainedRects() {
      var i = 0
      while i < freeRects.count {
        var j = i + 1
        var removedI = false
        while j < freeRects.count {
          if contains(freeRects[j], freeRects[i]) {
            freeRects.remove(at: i)
            removedI = true
            break
          }
          if contains(freeRects[i], freeRects[j]) {
            freeRects.remove(at: j)
          } else {
            j += 1
          }
        }
        if !removedI { i += 1 }
      }
    }

    private func contains(_ outer: PixelRect, _ inner: PixelRect) -> Bool {
      inner.x >= outer.x && inner.y >= outer.y
        && inner.maxX <= outer.maxX && inner.maxY <= outer.maxY
    }
  }

#endif
