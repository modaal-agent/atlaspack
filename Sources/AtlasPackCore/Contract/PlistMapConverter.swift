// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// Reads the incumbent `APPL` plist name-map and produces contract maps.
///
/// Migration is map-only: pages already shipping as RGBA8888 PVR are the right
/// bytes already, so an existing project re-targets by converting the map it
/// has rather than re-packing artwork it may no longer have the sources for.
///
/// Portable on purpose — this touches no pixels, so a migration can be checked
/// on CI.
public enum PlistMapConverter {
  public struct Page: Sendable {
    public var map: AtlasMap
    public var diagnostics: [Diagnostic]
    /// The page filename the plist named, before any renaming.
    public var originalImage: String
  }

  public static func convert(
    plistAt url: URL,
    atlasName: String? = nil
  ) throws -> [Page] {
    let data = try Data(contentsOf: url)
    return try convert(data: data, atlasName: atlasName ?? url.deletingPathExtension()
      .lastPathComponent)
  }

  public static func convert(data: Data, atlasName: String) throws -> [Page] {
    let parsed = try PropertyListSerialization.propertyList(
      from: data, options: [], format: nil)
    guard let root = parsed as? [String: Any] else {
      throw ContractError("", "plist root is not a dictionary")
    }
    if let format = root["format"] as? String, format != "APPL" {
      throw ContractError(
        "format",
        "expected an APPL-format plist, found '\(format)'")
    }
    guard let images = root["images"] as? [[String: Any]], !images.isEmpty else {
      throw ContractError("images", "missing or empty")
    }

    var pages: [Page] = []
    for (offset, image) in images.enumerated() {
      pages.append(
        try convertPage(image, atlasName: atlasName, pageIndex: offset + 1))
    }
    return pages
  }

  private static func convertPage(
    _ image: [String: Any],
    atlasName: String,
    pageIndex: Int
  ) throws -> Page {
    var diagnostics: [Diagnostic] = []

    guard let sizeText = image["size"] as? String else {
      throw ContractError("images[\(pageIndex - 1)].size", "missing")
    }
    let sizeValues = try numbers(in: sizeText, expected: 2, at: "size")
    let pageSize = PixelSize(w: Int(sizeValues[0]), h: Int(sizeValues[1]))

    let originalImage = (image["path"] as? String) ?? ""
    guard let subimages = image["subimages"] as? [[String: Any]] else {
      throw ContractError("images[\(pageIndex - 1)].subimages", "missing")
    }

    var entries: [AtlasMap.Entry] = []
    var sawRotation = false

    for sub in subimages {
      guard let producerName = sub["name"] as? String else {
        throw ContractError("subimages[].name", "missing")
      }
      let path = "subimages.\(producerName)"

      guard let rectText = sub["textureRect"] as? String else {
        throw ContractError("\(path).textureRect", "missing")
      }
      let rectValues = try numbers(in: rectText, expected: 4, at: "\(path).textureRect")
      let rect = PixelRect(
        x: Int(rectValues[0]), y: Int(rectValues[1]),
        w: Int(rectValues[2]), h: Int(rectValues[3]))

      let rotated = (sub["textureRotated"] as? Bool) ?? false
      if rotated { sawRotation = true }

      // `spriteSourceSize` in APPL is the *untrimmed* size, and `spriteOffset`
      // is the trimmed content's centre relative to the untrimmed centre, y-up.
      // Converting to the contract's top-left offset is the exact inverse of
      // the loader's anchoring arithmetic.
      var sourceSize = PixelSize(w: rect.w, h: rect.h)
      if let sourceText = sub["spriteSourceSize"] as? String {
        let values = try numbers(in: sourceText, expected: 2, at: "\(path).spriteSourceSize")
        sourceSize = PixelSize(w: Int(values[0]), h: Int(values[1]))
      }

      var offset = (x: 0.0, y: 0.0)
      if let offsetText = sub["spriteOffset"] as? String {
        let values = try numbers(in: offsetText, expected: 2, at: "\(path).spriteOffset")
        offset = (values[0], values[1])
      }

      let contentWidth = rect.w
      let contentHeight = rect.h
      let originX = offset.x + Double(sourceSize.w - contentWidth) / 2
      let originY = Double(sourceSize.h - contentHeight) / 2 - offset.y
      guard
        originX == originX.rounded(), originY == originY.rounded()
      else {
        throw ContractError(
          "\(path).spriteOffset",
          """
          offset (\(offset.x), \(offset.y)) against source size \
          \(sourceSize.description) and content \(contentWidth)×\(contentHeight) \
          gives a fractional origin (\(originX), \(originY)), which cannot be a \
          pixel rectangle.
          """)
      }

      let spriteSourceSize = PixelRect(
        x: Int(originX), y: Int(originY), w: contentWidth, h: contentHeight)
      let trimmed =
        spriteSourceSize != PixelRect(x: 0, y: 0, w: contentWidth, h: contentHeight)
        || sourceSize != PixelSize(w: contentWidth, h: contentHeight)

      let frame = Frame(
        frame: rect,
        rotated: rotated,
        trimmed: trimmed,
        spriteSourceSize: spriteSourceSize,
        sourceSize: sourceSize)

      let normalized = SpriteName.normalize(producerName)
      entries.append(
        AtlasMap.Entry(name: normalized, producerName: producerName, frame: frame))

      // Aliases are several names for one rect — legal, and a real space win.
      for alias in (sub["aliases"] as? [String]) ?? [] {
        entries.append(
          AtlasMap.Entry(
            name: SpriteName.normalize(alias), producerName: alias, frame: frame))
      }
    }

    if sawRotation {
      diagnostics.append(
        .warning(
          "plist.rotation-unverified",
          """
          this plist marks sprites as rotated. The APPL rotation convention has \
          not been checked against a sample the way the JSON one has, so the \
          converted map assumes textureRect is written in source orientation. \
          Run `atlaspack verify` on the result — a wrong assumption shows up as \
          out-of-bounds or overlapping frames — and check one rotated sprite on \
          screen before shipping.
          """))
    }

    let meta = Meta(
      app: ContractVersion.writerName,
      version: PageCompression.none.contractVersion,
      image: AtlasLayout.pageFilename(atlas: atlasName, page: pageIndex, compression: .none),
      format: PixelFormat.rgba8888.rawValue,
      size: pageSize,
      scale: "1",
      modaal: nil)

    return Page(
      map: AtlasMap(entries: entries, meta: meta),
      diagnostics: diagnostics,
      originalImage: originalImage)
  }

  /// Pulls the numbers out of `{1,2}` / `{{1,2},{3,4}}`.
  static func numbers(in text: String, expected: Int, at path: String) throws -> [Double] {
    var values: [Double] = []
    var current = ""
    for character in text {
      if character.isNumber || character == "." || character == "-" {
        current.append(character)
      } else if !current.isEmpty {
        values.append(Double(current) ?? .nan)
        current = ""
      }
    }
    if !current.isEmpty { values.append(Double(current) ?? .nan) }

    guard values.count == expected, !values.contains(where: { $0.isNaN }) else {
      throw ContractError(
        path, "expected \(expected) numbers in '\(text)', found \(values.count)")
    }
    return values
  }
}
