// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

public struct ValidationOptions: Sendable {
  /// 4096 is the safe universal texture ceiling and, at 64 MiB decoded, also
  /// the per-page memory line. Real shipped artwork sits exactly on it, so
  /// overflow is a normal event rather than a corner case.
  public var maxPageDimension: Int = 4096
  /// Below this fraction of the page covered, say so — a squared or
  /// power-of-two constraint left on in the packer costs real resident bytes.
  /// A hint, never a defect.
  public var lowCoverageWarning: Double = 0.60
  /// The alpha level at or above which a pixel is content. `1` means only
  /// fully transparent pixels are trimmable, which is the setting that keeps
  /// Trim from eating the soft edge of a glow.
  public var trimAlphaThreshold: UInt8 = 1
  /// Whether a map must carry `meta.modaal` — true for committed artifacts,
  /// false when checking a producer's raw export before conversion.
  public var requireModaalMeta: Bool = true

  public init() {}

  public var maxDecodedBytes: Int { maxPageDimension * maxPageDimension * 4 }
}

/// One page of an atlas: the map, and the page file it describes.
public struct PageDocument: Sendable {
  public var mapURL: URL
  public var map: AtlasMap
  /// Resolved from `meta.image`, next to the map. Nil when it is not there.
  public var pageURL: URL?
  /// 1-based, from the `<Name>.<n>.json` filename.
  public var index: Int

  public init(mapURL: URL, map: AtlasMap, pageURL: URL?, index: Int) {
    self.mapURL = mapURL
    self.map = map
    self.pageURL = pageURL
    self.index = index
  }
}

/// An atlas is an ordered set of `(page, map)` pairs.
public struct AtlasDocument: Sendable {
  public var name: String
  public var pages: [PageDocument]

  public init(name: String, pages: [PageDocument]) {
    self.name = name
    self.pages = pages.sorted { $0.index < $1.index }
  }
}

public struct AtlasValidator {
  public var options: ValidationOptions

  public init(options: ValidationOptions = ValidationOptions()) {
    self.options = options
  }

  /// Validates one atlas. `sourcesDirectory` enables the checks that need the
  /// artist's originals — Crop detection, scale detection, over-trimming, and
  /// digest freshness.
  public func validate(
    _ atlas: AtlasDocument,
    sourcesDirectory: URL? = nil,
    probe: some SpriteProbe = HeaderOnlySpriteProbe()
  ) -> [Diagnostic] {
    var diagnostics: [Diagnostic] = []

    guard !atlas.pages.isEmpty else {
      return [.error("atlas.empty", "atlas '\(atlas.name)' has no pages")]
    }

    for page in atlas.pages {
      diagnostics += validatePage(page, probe: probe)
    }
    diagnostics += validateAcrossPages(atlas)

    if let sourcesDirectory {
      diagnostics += validateAgainstSources(
        atlas, sourcesDirectory: sourcesDirectory, probe: probe)
      if !probe.canInspectPixels {
        diagnostics.append(
          .note(
            "sources.pixels-not-checked",
            """
            this build cannot decode images, so over-trimming was not checked. \
            Dimension-based checks — Crop, resampling, page size — did run.
            """))
      }
    } else {
      diagnostics.append(
        .note(
          "sources.not-checked",
          """
          no --sources given, so Crop-vs-Trim, resampling and over-trimming were \
          not checked. Those need the artwork in Art/<Atlas>/.
          """))
    }

    return diagnostics
  }

  // MARK: - One page

  private func validatePage(_ page: PageDocument, probe: some SpriteProbe) -> [Diagnostic] {
    var diagnostics: [Diagnostic] = []
    let location = page.mapURL.lastPathComponent
    let map = page.map
    let size = map.meta.size

    if map.meta.scale != "1" {
      diagnostics.append(
        .error(
          "meta.scale",
          """
          scale is '\(map.meta.scale)', not 1. Anything else resamples, and \
          sourceSize then describes the scaled image rather than the artist's file.
          """, location: location))
    }

    if options.requireModaalMeta, map.meta.modaal == nil {
      diagnostics.append(
        .error(
          "meta.modaal.missing",
          """
          no meta.modaal block — this looks like raw producer output. Run \
          `atlaspack convert` to premultiply the page and stamp the contract metadata.
          """, location: location))
    }

    // Page dimensions, budget, and the page file itself.
    if size.w <= 0 || size.h <= 0 {
      diagnostics.append(
        .error("meta.size", "page size \(size.description) is degenerate", location: location))
    }
    if size.w > options.maxPageDimension || size.h > options.maxPageDimension {
      diagnostics.append(
        .error(
          "page.over-ceiling",
          """
          page is \(size.description), over the \(options.maxPageDimension)× \
          \(options.maxPageDimension) ceiling. Split the atlas across pages.
          """, location: location))
    }
    let decodedBytes = size.area * 4
    if decodedBytes > options.maxDecodedBytes {
      diagnostics.append(
        .error(
          "page.over-budget",
          """
          page decodes to \(formatBytes(decodedBytes)), over the \
          \(formatBytes(options.maxDecodedBytes)) per-page budget.
          """, location: location))
    }

    if let pageURL = page.pageURL {
      do {
        let actual = try probe.size(ofFileAt: pageURL)
        if actual != size {
          diagnostics.append(
            .error(
              "page.size-mismatch",
              """
              map says the page is \(size.description) but \
              \(pageURL.lastPathComponent) is \(actual.description).
              """, location: location))
        }
        if pageURL.pathExtension.lowercased() == "pvr" {
          diagnostics += validatePVRPage(at: pageURL, map: map, location: location)
        }
      } catch {
        diagnostics.append(
          .error(
            "page.unreadable", "\(pageURL.lastPathComponent): \(error)", location: location))
      }
    } else {
      diagnostics.append(
        .error(
          "page.missing",
          "meta.image is '\(map.meta.image)' but no such file sits next to the map",
          location: location))
    }

    // Frame geometry.
    var coveredArea = 0
    for entry in map.entries {
      let frame = entry.frame
      let sheet = frame.sheetRect
      let name = entry.name

      if frame.frame.w <= 0 || frame.frame.h <= 0 {
        diagnostics.append(
          .error("frame.degenerate", "'\(name)' has a zero or negative dimension",
            location: location))
        continue
      }
      coveredArea += sheet.w * sheet.h

      if sheet.x < 0 || sheet.y < 0 || sheet.maxX > size.w || sheet.maxY > size.h {
        diagnostics.append(
          .error(
            "frame.out-of-bounds",
            """
            '\(name)' occupies \(sheet.description) which runs outside the \
            \(size.description) page\(frame.rotated ? " (rotated: the sheet rect is the frame transposed)" : "").
            """, location: location))
      }

      // A trimmed sprite's content must sit inside its own logical bounds.
      let sss = frame.spriteSourceSize
      if sss.x < 0 || sss.y < 0
        || sss.maxX > frame.sourceSize.w || sss.maxY > frame.sourceSize.h
      {
        diagnostics.append(
          .error(
            "frame.trim-out-of-bounds",
            """
            '\(name)' has spriteSourceSize \(sss.description) outside its \
            sourceSize \(frame.sourceSize.description).
            """, location: location))
      }
      if sss.w != frame.frame.w || sss.h != frame.frame.h {
        diagnostics.append(
          .error(
            "frame.trim-extent",
            """
            '\(name)' has spriteSourceSize \(sss.w)×\(sss.h) but its frame is \
            \(frame.frame.w)×\(frame.frame.h); the trimmed content and the packed \
            rect must be the same size.
            """, location: location))
      }
      if !frame.trimmed,
        sss != PixelRect(x: 0, y: 0, w: frame.frame.w, h: frame.frame.h)
      {
        diagnostics.append(
          .error(
            "frame.untrimmed-offset",
            """
            '\(name)' is not marked trimmed but carries a non-zero \
            spriteSourceSize offset \(sss.description).
            """, location: location))
      }

      // pivot: honoured or rejected, never dropped.
      if let pivot = frame.pivot, !pivot.isCenter {
        diagnostics.append(
          .error(
            "frame.pivot-unsupported",
            """
            '\(name)' declares pivot (\(pivot.x), \(pivot.y)). Only the default \
            (0.5, 0.5) is supported: which corner (0, 0) denotes is not settled, \
            and guessing misplaces the sprite by its own size with nothing to see. \
            Reset the pivot in the packer, or pin the convention before enabling it.
            """, location: location))
      }
    }

    // Partial overlap is an error; identical rects are aliases and legal.
    let entries = map.entries
    for i in entries.indices {
      for j in entries.index(after: i)..<entries.endIndex {
        let a = entries[i].frame.sheetRect
        let b = entries[j].frame.sheetRect
        if a == b { continue }
        if a.intersectionArea(with: b) > 0 {
          diagnostics.append(
            .error(
              "frame.overlap",
              """
              '\(entries[i].name)' \(a.description) and '\(entries[j].name)' \
              \(b.description) partially overlap.
              """, location: location))
        }
      }
    }

    if size.area > 0 {
      let coverage = Double(coveredArea) / Double(size.area)
      if coverage < options.lowCoverageWarning {
        diagnostics.append(
          .warning(
            "page.low-coverage",
            """
            sprites cover \(String(format: "%.1f", coverage * 100))% of the page, \
            so \(formatBytes(Int(Double(decodedBytes) * (1 - coverage)))) of the \
            \(formatBytes(decodedBytes)) it will occupy is empty. Common causes \
            are a power-of-two or squared size constraint left on in the packer, \
            or sprites whose shapes simply do not tile — a hint, not a defect.
            """, location: location))
      }
    }

    return diagnostics
  }

  private func validatePVRPage(at url: URL, map: AtlasMap, location: String) -> [Diagnostic] {
    var diagnostics: [Diagnostic] = []
    do {
      let header = try PVR.readHeader(ofFileAt: url)
      if !header.premultiplied {
        diagnostics.append(
          .error(
            "page.straight-alpha",
            """
            \(url.lastPathComponent) is not marked premultiplied. Packers export \
            straight alpha by default; `atlaspack convert` premultiplies.
            """, location: location))
      }
      if !header.isSRGB {
        diagnostics.append(
          .error(
            "page.color-space",
            "\(url.lastPathComponent) is not tagged sRGB (colourSpace=\(header.colourSpace))",
            location: location))
      }
      if let modaal = map.meta.modaal {
        if modaal.premultiplied != header.premultiplied {
          diagnostics.append(
            .error(
              "meta.modaal.premultiplied",
              """
              map says premultiplied=\(modaal.premultiplied) but the page header \
              says \(header.premultiplied).
              """, location: location))
        }
        let headerSpace = header.isSRGB ? "sRGB" : "linear"
        if modaal.colorSpace != headerSpace {
          diagnostics.append(
            .error(
              "meta.modaal.colorSpace",
              "map says colorSpace='\(modaal.colorSpace)' but the page is \(headerSpace)",
              location: location))
        }
      }
      let expected = header.pixelDataOffset + header.pixelDataLength
      let actual =
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
      if let actual, actual != expected {
        diagnostics.append(
          .error(
            "page.truncated",
            "\(url.lastPathComponent) is \(actual) bytes; the header describes \(expected)",
            location: location))
      }
    } catch {
      diagnostics.append(
        .error("page.unreadable", "\(url.lastPathComponent): \(error)", location: location))
    }
    return diagnostics
  }

  // MARK: - Across the atlas's pages

  private func validateAcrossPages(_ atlas: AtlasDocument) -> [Diagnostic] {
    var diagnostics: [Diagnostic] = []

    // Page indices run from 1 with no gaps.
    for (offset, page) in atlas.pages.enumerated() {
      let expected = offset + 1
      if page.index != expected {
        diagnostics.append(
          .error(
            "atlas.page-index",
            """
            expected page \(expected) of '\(atlas.name)' but found page \(page.index) \
            (\(page.mapURL.lastPathComponent)). Pages are numbered from 1 with no gaps.
            """))
      }
      if let modaal = page.map.meta.modaal, modaal.page != page.index {
        diagnostics.append(
          .error(
            "atlas.page-index-mismatch",
            "\(page.mapURL.lastPathComponent) is page \(page.index) by filename "
              + "but meta.modaal.page says \(modaal.page)"))
      }
      if let modaal = page.map.meta.modaal, modaal.atlas != atlas.name {
        diagnostics.append(
          .error(
            "atlas.name-mismatch",
            "\(page.mapURL.lastPathComponent) is part of '\(atlas.name)' by filename "
              + "but meta.modaal.atlas says '\(modaal.atlas)'"))
      }
    }

    // Names are unique across the whole atlas, not just within a page.
    var owner: [String: String] = [:]
    for page in atlas.pages {
      for entry in page.map.entries {
        let here = page.mapURL.lastPathComponent
        if let previous = owner[entry.name] {
          diagnostics.append(
            .error(
              "atlas.duplicate-name",
              "'\(entry.name)' appears in both \(previous) and \(here)"))
        } else {
          owner[entry.name] = here
        }
      }
    }

    // Every page of one atlas describes the same artwork.
    let digests = Set(atlas.pages.compactMap { $0.map.meta.modaal?.sourceDigest })
    if digests.count > 1 {
      diagnostics.append(
        .error(
          "atlas.digest-split",
          """
          pages of '\(atlas.name)' carry \(digests.count) different sourceDigest \
          values, so they were not packed from the same artwork in the same run.
          """))
    }

    return diagnostics
  }

  // MARK: - Against the artist's originals

  private func validateAgainstSources(
    _ atlas: AtlasDocument,
    sourcesDirectory: URL,
    probe: some SpriteProbe
  ) -> [Diagnostic] {
    var diagnostics: [Diagnostic] = []

    let sources: [SourceDigest.Source]
    do {
      sources = try SourceDigest.sources(in: sourcesDirectory)
    } catch {
      return [.error("sources.unreadable", "\(sourcesDirectory.path): \(error)")]
    }
    if sources.isEmpty {
      return [
        .error("sources.empty", "no sprite files under \(sourcesDirectory.path)")
      ]
    }

    // Staleness — the check that makes committing generated artifacts safe.
    if atlas.pages.first?.map.meta.modaal?.sourceDigest == nil {
      diagnostics.append(
        .warning(
          "sources.no-digest",
          """
          '\(atlas.name)' carries no sourceDigest, so drift between the artwork \
          and the committed page cannot be detected. Re-convert with --sources, \
          or re-pack, to record one.
          """))
    }
    if let recorded = atlas.pages.first?.map.meta.modaal?.sourceDigest {
      do {
        let actual = try SourceDigest.compute(for: sources)
        if actual != recorded {
          diagnostics.append(
            .error(
              "sources.drift",
              """
              the artwork in \(sourcesDirectory.lastPathComponent) has changed since \
              '\(atlas.name)' was packed (digest \(shorten(recorded)) → \
              \(shorten(actual))). Re-run the pack script and commit the result.
              """))
        }
      } catch {
        diagnostics.append(.error("sources.digest-failed", "\(error)"))
      }
    }

    let byName = Dictionary(uniqueKeysWithValues: sources.map { ($0.name, $0) })
    var packedNames: Set<String> = []

    for page in atlas.pages {
      let location = page.mapURL.lastPathComponent
      for entry in page.map.entries {
        packedNames.insert(entry.name)
        guard let source = byName[entry.name] else {
          diagnostics.append(
            .warning(
              "sources.missing",
              "'\(entry.name)' is in the map but has no source file under "
                + sourcesDirectory.lastPathComponent, location: location))
          continue
        }
        diagnostics += compare(entry: entry, to: source, probe: probe, location: location)
      }
    }

    for source in sources where !packedNames.contains(source.name) {
      diagnostics.append(
        .warning(
          "sources.unpacked",
          "'\(source.name)' exists in \(sourcesDirectory.lastPathComponent) but is in "
            + "no page of '\(atlas.name)'"))
    }

    return diagnostics
  }

  private func compare(
    entry: AtlasMap.Entry,
    to source: SourceDigest.Source,
    probe: some SpriteProbe,
    location: String
  ) -> [Diagnostic] {
    var diagnostics: [Diagnostic] = []
    let frame = entry.frame

    let sourceSize: PixelSize
    do {
      sourceSize = try probe.size(ofFileAt: source.url)
    } catch {
      return [
        .error("sources.unreadable", "\(source.url.lastPathComponent): \(error)",
          location: location)
      ]
    }

    // sourceSize is the artist's file, trimmed or not — trimming records the
    // margin, it does not change what the sprite logically is.
    if frame.sourceSize != sourceSize {
      let recorded = frame.sourceSize
      if !frame.trimmed, recorded.w <= sourceSize.w, recorded.h <= sourceSize.h,
        recorded != sourceSize
      {
        diagnostics.append(
          .error(
            "sprite.cropped",
            """
            '\(entry.name)' is \(sourceSize.description) on disk but the map says \
            \(recorded.description) with trimmed:false. That is the signature of \
            trim mode "Crop", which removes the transparent margin and records \
            nothing — the sprite silently changes size, asymmetrically. Use "Trim".
            """, location: location))
      } else {
        diagnostics.append(
          .error(
            "sprite.size-mismatch",
            """
            '\(entry.name)' is \(sourceSize.description) on disk but the map says \
            \(recorded.description). If the packer is scaling, set scale back to 1.
            """, location: location))
      }
      return diagnostics
    }

    // Over-trimming: the recorded content rect must not be tighter than the
    // source's own non-transparent bounds, or a soft edge was cut off.
    guard frame.trimmed else { return diagnostics }
    do {
      guard
        let bounds = try probe.opaqueBounds(
          ofFileAt: source.url, alphaThreshold: options.trimAlphaThreshold)
      else {
        return diagnostics  // reported once, globally, by the caller
      }
      let recorded = frame.spriteSourceSize
      if bounds.w == 0 || bounds.h == 0 { return diagnostics }
      if recorded.x > bounds.x || recorded.y > bounds.y
        || recorded.maxX < bounds.maxX || recorded.maxY < bounds.maxY
      {
        diagnostics.append(
          .error(
            "sprite.over-trimmed",
            """
            '\(entry.name)' keeps \(recorded.description) but the artwork has \
            content out to \(bounds.description). Pixels that are not fully \
            transparent were trimmed away — lower the packer's trim threshold to 1, \
            which trims only fully transparent pixels.
            """, location: location))
      }
    } catch {
      diagnostics.append(
        .warning(
          "sprite.probe-failed", "\(source.url.lastPathComponent): \(error)",
          location: location))
    }
    return diagnostics
  }

  private func shorten(_ digest: String) -> String {
    let body = digest.hasPrefix("sha256:") ? String(digest.dropFirst(7)) : digest
    return String(body.prefix(12))
  }

  private func formatBytes(_ count: Int) -> String {
    String(format: "%.2f MiB", Double(count) / (1024 * 1024))
  }
}
