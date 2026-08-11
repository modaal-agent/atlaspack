// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation
import Testing

@testable import AtlasPackCore

@Suite("Rotation-aware geometry")
struct GeometryTests {
  /// Verbatim from a measured TexturePacker export: a 44×380
  /// sprite rotated onto a 4056×3848 page at (1601, 3537).
  ///
  /// Read without transposing, it ends at y = 3917 — 69 px past the bottom of
  /// the page. That reading produced 17 false overlaps and 2 false
  /// out-of-bounds on a perfectly good export, and it is the single mistake a
  /// validator is most likely to make.
  @Test("a rotated frame occupies the transposed rect")
  func rotatedFrameTransposes() {
    let frame = Frame(
      frame: PixelRect(x: 1601, y: 3537, w: 44, h: 380), rotated: true)

    #expect(frame.sheetRect == PixelRect(x: 1601, y: 3537, w: 380, h: 44))
    #expect(frame.sheetRect.maxY == 3581)
    // The naive reading is what must not happen.
    #expect(frame.frame.maxY == 3917)
  }

  @Test("an unrotated frame is its own sheet rect")
  func unrotatedFrameIsIdentity() {
    let frame = Frame(frame: PixelRect(x: 10, y: 20, w: 30, h: 40))
    #expect(frame.sheetRect == frame.frame)
  }

  @Test("touching rectangles do not overlap")
  func touchingRectsDoNotOverlap() {
    let a = PixelRect(x: 0, y: 0, w: 10, h: 10)
    let b = PixelRect(x: 10, y: 0, w: 10, h: 10)
    let c = PixelRect(x: 0, y: 10, w: 10, h: 10)
    #expect(a.intersectionArea(with: b) == 0)
    #expect(a.intersectionArea(with: c) == 0)
  }

  @Test("overlapping rectangles report their shared area")
  func overlapArea() {
    let a = PixelRect(x: 0, y: 0, w: 10, h: 10)
    let b = PixelRect(x: 5, y: 5, w: 10, h: 10)
    #expect(a.intersectionArea(with: b) == 25)
  }

  @Test("a centre pivot is its own mirror under either y convention")
  func centrePivotIsUnambiguous() {
    #expect(Pivot.center.isCenter)
    #expect(Pivot(x: 0.5, y: 0.5).isCenter)
    #expect(!Pivot(x: 0, y: 0).isCenter)
    // 1 - 0.5 == 0.5: the reason the default needs no decision at all.
    #expect(1 - Pivot.center.y == Pivot.center.y)
  }
}

@Suite("Sprite name normalization")
struct SpriteNameTests {
  @Test(
    "one trailing image extension comes off",
    arguments: [
      ("big_board.png", "big_board"),
      ("big_board.PNG", "big_board"),
      ("big_board", "big_board"),
      ("ui/close.jpg", "ui/close"),
      ("sprite.9.png", "sprite.9"),
      // Only one extension: this is not ours to collapse further.
      ("odd.png.png", "odd.png"),
      // Not an image extension, so it stays.
      ("version.1.2", "version.1.2"),
      ("card.big", "card.big"),
    ])
  func normalization(input: String, expected: String) {
    #expect(SpriteName.normalize(input) == expected)
  }
}
