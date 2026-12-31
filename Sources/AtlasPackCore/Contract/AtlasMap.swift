// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// A rectangle in page pixels, top-left origin — the coordinate system every
/// producer writes. The y-flip to SpriteKit's bottom-left origin belongs in the
/// loader, not here.
public struct PixelRect: Equatable, Sendable {
  public var x: Int
  public var y: Int
  public var w: Int
  public var h: Int

  public init(x: Int, y: Int, w: Int, h: Int) {
    self.x = x
    self.y = y
    self.w = w
    self.h = h
  }

  public var maxX: Int { x + w }
  public var maxY: Int { y + h }

  /// Shared area with another rect — 0 when they only touch.
  public func intersectionArea(with other: PixelRect) -> Int {
    let dx = min(maxX, other.maxX) - max(x, other.x)
    let dy = min(maxY, other.maxY) - max(y, other.y)
    guard dx > 0, dy > 0 else { return 0 }
    return dx * dy
  }

  public var description: String { "(\(x), \(y), \(w)×\(h))" }
}

public struct PixelSize: Equatable, Sendable {
  public var w: Int
  public var h: Int

  public init(w: Int, h: Int) {
    self.w = w
    self.h = h
  }

  public var area: Int { w * h }
  public var description: String { "\(w)×\(h)" }
}

/// A sprite's pivot in unit coordinates. Absent means the default.
public struct Pivot: Equatable, Sendable {
  public var x: Double
  public var y: Double

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }

  public static let center = Pivot(x: 0.5, y: 0.5)

  /// `(0.5, 0.5)` is `SKSpriteNode`'s own default `anchorPoint`, so it needs no
  /// handling at all, and it is its own mirror: `1 - 0.5 == 0.5`, so it means
  /// the same point whichever corner y is measured from. Producers stamp it on
  /// every frame once pivot points are enabled, which is why the common case
  /// costs nothing. (The origin is in fact the **top**, matching every other
  /// coordinate in the format — but nothing here depends on that.)
  public var isCenter: Bool { x == 0.5 && y == 0.5 }
}

/// One sprite's placement, in the producer's own terms.
public struct Frame: Equatable, Sendable {
  /// The sprite's rect **in source orientation**. When `rotated` is true this
  /// is *not* the rect it occupies on the page — see `sheetRect`.
  public var frame: PixelRect
  public var rotated: Bool
  public var trimmed: Bool
  /// The trimmed content's offset and extent within the untrimmed sprite.
  public var spriteSourceSize: PixelRect
  /// The untrimmed logical size — what the artist drew.
  public var sourceSize: PixelSize
  /// `nil` when the producer wrote no `pivot` key. Never silently dropped:
  /// a value that is present and not `(0.5, 0.5)` is honoured or rejected.
  public var pivot: Pivot?

  public init(
    frame: PixelRect,
    rotated: Bool = false,
    trimmed: Bool = false,
    spriteSourceSize: PixelRect? = nil,
    sourceSize: PixelSize? = nil,
    pivot: Pivot? = nil
  ) {
    self.frame = frame
    self.rotated = rotated
    self.trimmed = trimmed
    self.spriteSourceSize =
      spriteSourceSize ?? PixelRect(x: 0, y: 0, w: frame.w, h: frame.h)
    self.sourceSize = sourceSize ?? PixelSize(w: frame.w, h: frame.h)
    self.pivot = pivot
  }

  /// **The rule that the whole contract turns on.**
  ///
  /// For a rotated frame, `frame.w`/`frame.h` stay in *source* orientation
  /// while the sprite occupies the transposed rect on the page. Read it the
  /// other way and a real export reports 17 overlapping pairs and 2 frames past
  /// the page edge — the checker is wrong, not the export. Every bounds,
  /// overlap and coverage computation goes through this property so there is
  /// exactly one place to get it right.
  public var sheetRect: PixelRect {
    rotated
      ? PixelRect(x: frame.x, y: frame.y, w: frame.h, h: frame.w)
      : frame
  }
}

/// One page's name map: the parsed, normalized contract document.
public struct AtlasMap: Sendable {
  public struct Entry: Sendable {
    /// The normalized (extensionless) name — what the loader and the enum use.
    public var name: String
    /// Exactly what the producer wrote, kept for diagnostics.
    public var producerName: String
    public var frame: Frame

    public init(name: String, producerName: String, frame: Frame) {
      self.name = name
      self.producerName = producerName
      self.frame = frame
    }
  }

  /// Sorted by `name`, always — map order is the output's determinism.
  public var entries: [Entry]
  public var meta: Meta

  public init(entries: [Entry], meta: Meta) {
    self.entries = entries.sorted { $0.name < $1.name }
    self.meta = meta
  }

  public subscript(name: String) -> Frame? {
    entries.first { $0.name == name }?.frame
  }

  public var names: [String] { entries.map(\.name) }
}

public struct Meta: Sendable {
  public var app: String
  public var version: String
  /// The page file this map describes, as a bare filename.
  public var image: String
  public var format: String
  public var size: PixelSize
  public var scale: String
  /// Present only on maps that went through `atlaspack`. Its absence is what
  /// distinguishes raw producer output from a committed, converted artifact.
  public var modaal: ModaalMeta?

  public init(
    app: String,
    version: String,
    image: String,
    format: String,
    size: PixelSize,
    scale: String,
    modaal: ModaalMeta? = nil
  ) {
    self.app = app
    self.version = version
    self.image = image
    self.format = format
    self.size = size
    self.scale = scale
    self.modaal = modaal
  }
}

/// Our own `meta` block. Unknown keys here are an error rather than ignored:
/// this namespace is ours, so a typo in it is a real mistake and not somebody
/// else's extension.
public struct ModaalMeta: Sendable, Equatable {
  public var premultiplied: Bool
  public var colorSpace: String
  /// Absent when the artwork was not available at conversion time — migrating
  /// a shipped atlas whose sources are long gone is a real case, and refusing
  /// it would push people back to hand-editing maps. `verify` says plainly
  /// that staleness cannot be checked without it.
  public var sourceDigest: String?
  /// 1-based page index within the atlas.
  public var page: Int
  public var atlas: String

  public init(
    premultiplied: Bool,
    colorSpace: String,
    sourceDigest: String?,
    page: Int,
    atlas: String
  ) {
    self.premultiplied = premultiplied
    self.colorSpace = colorSpace
    self.sourceDigest = sourceDigest
    self.page = page
    self.atlas = atlas
  }

  static let knownKeys: Set<String> = [
    "premultiplied", "colorSpace", "sourceDigest", "page", "atlas",
  ]
}

/// The versions of the contract.
///
/// 1.1 has packed pages. A map says 1.1 only when its page is one, so whatever
/// reads 1.0 goes on reading the atlases that need no more.
public enum ContractVersion {
  /// The newest one this build writes.
  public static let current = "1.1"
  /// Those it reads.
  static let known = ["1.0", "1.1"]
  public static let writerName = "atlaspack"
}

/// Sprite-name normalization.
public enum SpriteName {
  /// Extensions stripped on ingest. A single trailing one, case-insensitively.
  public static let imageExtensions: Set<String> = [
    "png", "jpg", "jpeg", "tga", "bmp", "gif", "tif", "tiff", "psd", "webp",
  ]

  /// Strips **one** trailing image extension, if present.
  ///
  /// Requiring extensionless names outright would reject TexturePacker's
  /// default output (`trimSpriteNames` is off by default), and a contract that
  /// fails on a producer's defaults is a contract nobody meets. Only one
  /// extension comes off, so `foo.png.png` normalizes to `foo.png` rather than
  /// collapsing further than the producer meant.
  public static func normalize(_ raw: String) -> String {
    guard let dot = raw.lastIndex(of: ".") else { return raw }
    let ext = String(raw[raw.index(after: dot)...]).lowercased()
    guard imageExtensions.contains(ext) else { return raw }
    return String(raw[raw.startIndex..<dot])
  }
}
