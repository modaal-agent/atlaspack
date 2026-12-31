// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation
import Testing

@testable import AtlasPackCore

@Suite("The validator")
struct ValidatorTests {
  /// Builds an atlas on disk and validates it.
  private func validate(
    _ json: String,
    pageWidth: Int,
    pageHeight: Int,
    pageName: String = "Test.1.pvr",
    mapName: String = "Test.1.json",
    premultiplied: Bool = true,
    sRGB: Bool = true,
    pagePixels: [UInt8]? = nil,
    options: ValidationOptions = ValidationOptions(),
    writePage: Bool = true
  ) throws -> [Diagnostic] {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }
    if writePage {
      try directory.writePage(
        pageName, width: pageWidth, height: pageHeight,
        premultiplied: premultiplied, sRGB: sRGB, pixels: pagePixels)
    }
    let mapURL = try directory.write(json, to: mapName)
    let atlases = try AtlasLayout.load(paths: [mapURL])
    return AtlasValidator(options: options).validate(atlases[0])
  }

  @Test("a clean atlas produces no errors")
  func cleanAtlasPasses() throws {
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite("a", x: 0, y: 0, w: 32, h: 32),
        MapFixture.Sprite("b", x: 32, y: 0, w: 32, h: 32),
      ],
      pageWidth: 64, pageHeight: 32)
    let diagnostics = try validate(json, pageWidth: 64, pageHeight: 32)
    #expect(!diagnostics.hasErrors)
  }

  /// The rotation regression, as a test: this map is **valid**, and a validator
  /// that forgets to transpose rotated frames reports it as broken.
  @Test("a rotated frame at the page edge is not out of bounds")
  func rotatedFrameNearEdgeIsValid() throws {
    // 44×380 rotated, occupying 380×44 ending at y = 3581 on a 3848-tall page.
    // Read untransposed it would end at 3917 — 69 px past the edge.
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite("cbg_big_r", x: 1601, y: 3537, w: 44, h: 380, rotated: true)
      ],
      pageWidth: 4056, pageHeight: 3848)
    let diagnostics = try validate(json, pageWidth: 4056, pageHeight: 3848)
    #expect(!diagnostics.codes().contains("frame.out-of-bounds"))
    #expect(!diagnostics.hasErrors)
  }

  /// The other half of the same mistake: two rotated frames that are adjacent
  /// when read correctly, and overlapping when read naively.
  @Test("adjacent rotated frames are not overlapping")
  func adjacentRotatedFramesDoNotOverlap() throws {
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite("a", x: 0, y: 0, w: 20, h: 100, rotated: true),
        MapFixture.Sprite("b", x: 0, y: 20, w: 20, h: 100, rotated: true),
      ],
      pageWidth: 128, pageHeight: 128)
    let diagnostics = try validate(json, pageWidth: 128, pageHeight: 128)
    #expect(!diagnostics.codes().contains("frame.overlap"))
  }

  @Test("a genuinely out-of-bounds frame is caught")
  func outOfBoundsIsCaught() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 100, y: 0, w: 40, h: 10)],
      pageWidth: 128, pageHeight: 128)
    let diagnostics = try validate(json, pageWidth: 128, pageHeight: 128)
    #expect(diagnostics.codes().contains("frame.out-of-bounds"))
  }

  @Test("partial overlap is an error")
  func partialOverlapIsCaught() throws {
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite("a", x: 0, y: 0, w: 20, h: 20),
        MapFixture.Sprite("b", x: 10, y: 10, w: 20, h: 20),
      ],
      pageWidth: 128, pageHeight: 128)
    let diagnostics = try validate(json, pageWidth: 128, pageHeight: 128)
    #expect(diagnostics.codes().contains("frame.overlap"))
  }

  /// `autoAliasEnabled` defaults on in TexturePacker and collapses duplicate
  /// sprites onto one rect under several names. A flat "frames must not
  /// overlap" rule would have banned a real space win.
  @Test("identical rects are aliases and legal")
  func identicalRectsAreAliases() throws {
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite("button", x: 0, y: 0, w: 20, h: 20),
        MapFixture.Sprite("button_copy", x: 0, y: 0, w: 20, h: 20),
      ],
      pageWidth: 128, pageHeight: 128)
    let diagnostics = try validate(json, pageWidth: 128, pageHeight: 128)
    #expect(!diagnostics.codes().contains("frame.overlap"))
    #expect(!diagnostics.hasErrors)
  }

  @Test("a page whose real size differs from the map is caught")
  func pageSizeMismatchIsCaught() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
      pageWidth: 64, pageHeight: 64)
    // The map says 64×64; the file on disk is 32×32.
    let diagnostics = try validate(json, pageWidth: 32, pageHeight: 32)
    #expect(diagnostics.codes().contains("page.size-mismatch"))
  }

  @Test("a missing page file is caught")
  func missingPageIsCaught() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
      pageWidth: 64, pageHeight: 64)
    let diagnostics = try validate(
      json, pageWidth: 64, pageHeight: 64, writePage: false)
    #expect(diagnostics.codes().contains("page.missing"))
  }

  /// Packers export straight alpha by default, so this is the normal input to
  /// `convert` rather than an edge case.
  @Test("a straight-alpha page is rejected")
  func straightAlphaPageIsRejected() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
      pageWidth: 64, pageHeight: 64)
    let diagnostics = try validate(
      json, pageWidth: 64, pageHeight: 64, premultiplied: false)
    #expect(diagnostics.codes().contains("page.straight-alpha"))
  }

  /// The flag is written by whoever wrote the file, so on its own it proves
  /// nothing. This page passes every other check in the tool.
  @Test("a page that claims premultiplied and holds straight alpha is rejected")
  func straightAlphaPixelsUnderAPremultipliedFlagAreRejected() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
      pageWidth: 64, pageHeight: 64)
    let diagnostics = try validate(
      json, pageWidth: 64, pageHeight: 64, premultiplied: true,
      pagePixels: TemporaryDirectory.rampPixels(width: 64, height: 64, premultiplied: false))

    #expect(diagnostics.codes().contains("page.pixels-not-premultiplied"))
    // Not the flag check: the flag is set, and that is the point.
    #expect(!diagnostics.codes().contains("page.straight-alpha"))
  }

  /// The other half, and the one that would make the check worthless if it
  /// failed: correctly premultiplied artwork with plenty of partial alpha must
  /// pass. Rounding cannot push `c * a / 255` above `a`, so there is no
  /// tolerance here to get wrong.
  @Test("a genuinely premultiplied page with soft edges passes")
  func premultipliedPixelsPass() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
      pageWidth: 64, pageHeight: 64)
    let diagnostics = try validate(
      json, pageWidth: 64, pageHeight: 64, premultiplied: true,
      pagePixels: TemporaryDirectory.rampPixels(width: 64, height: 64, premultiplied: true))

    #expect(!diagnostics.codes().contains("page.pixels-not-premultiplied"))
    #expect(!diagnostics.hasErrors)
  }

  @Test("a page that is not sRGB is rejected")
  func nonSRGBPageIsRejected() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
      pageWidth: 64, pageHeight: 64)
    let diagnostics = try validate(json, pageWidth: 64, pageHeight: 64, sRGB: false)
    #expect(diagnostics.codes().contains("page.color-space"))
  }

  @Test("a page over the ceiling is rejected")
  func oversizedPageIsRejected() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
      pageWidth: 8192, pageHeight: 64)
    var options = ValidationOptions()
    options.maxPageDimension = 4096
    // Skip writing a 2 GB page; the size rule fires on the map alone.
    let diagnostics = try validate(
      json, pageWidth: 8192, pageHeight: 64, options: options, writePage: false)
    #expect(diagnostics.codes().contains("page.over-ceiling"))
  }

  /// The y origin is known — the top — but nothing downstream applies a pivot
  /// yet, and a key that is recorded and then ignored is the failure this
  /// refusal exists to prevent. So it is refused by name rather than dropped.
  @Test("a non-default pivot is refused, naming the sprite")
  func nonDefaultPivotIsRefused() throws {
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8, pivot: (x: 0.5, y: 0.5)),
        MapFixture.Sprite("popup_bg", x: 16, y: 0, w: 8, h: 8, pivot: (x: 0, y: 0)),
      ],
      pageWidth: 64, pageHeight: 64)
    let diagnostics = try validate(json, pageWidth: 64, pageHeight: 64)
    let pivot = diagnostics.first(code: "frame.pivot-unsupported")
    #expect(pivot != nil)
    #expect(pivot?.message.contains("popup_bg") == true)
    // The default pivot is silent — it needs no handling.
    #expect(diagnostics.filter { $0.code == "frame.pivot-unsupported" }.count == 1)
  }

  @Test("a scale other than 1 is rejected")
  func scaleIsRejected() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
      pageWidth: 64, pageHeight: 64, scale: "0.5")
    let diagnostics = try validate(json, pageWidth: 64, pageHeight: 64)
    #expect(diagnostics.codes().contains("meta.scale"))
  }

  @Test("raw producer output is told to run convert")
  func rawOutputIsFlagged() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
      pageWidth: 64, pageHeight: 64, includeModaal: false)
    let diagnostics = try validate(json, pageWidth: 64, pageHeight: 64)
    #expect(diagnostics.codes().contains("meta.modaal.missing"))

    var lenient = ValidationOptions()
    lenient.requireModaalMeta = false
    let allowed = try validate(json, pageWidth: 64, pageHeight: 64, options: lenient)
    #expect(!allowed.codes().contains("meta.modaal.missing"))
  }

  @Test("an untrimmed frame carrying a trim offset is rejected")
  func untrimmedOffsetIsRejected() throws {
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite(
          "a", x: 0, y: 0, w: 8, h: 8, trimmed: false,
          sourceSize: (w: 12, h: 12), spriteSourceSize: (x: 2, y: 2, w: 8, h: 8))
      ],
      pageWidth: 64, pageHeight: 64)
    let diagnostics = try validate(json, pageWidth: 64, pageHeight: 64)
    #expect(diagnostics.codes().contains("frame.untrimmed-offset"))
  }

  @Test("a trim rect outside its own source bounds is rejected")
  func trimOutOfBoundsIsRejected() throws {
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite(
          "a", x: 0, y: 0, w: 8, h: 8, trimmed: true,
          sourceSize: (w: 10, h: 10), spriteSourceSize: (x: 5, y: 5, w: 8, h: 8))
      ],
      pageWidth: 64, pageHeight: 64)
    let diagnostics = try validate(json, pageWidth: 64, pageHeight: 64)
    #expect(diagnostics.codes().contains("frame.trim-out-of-bounds"))
  }

  @Test("a trimmed sprite is valid when its geometry is consistent")
  func consistentTrimPasses() throws {
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite(
          "a", x: 0, y: 0, w: 6, h: 6, trimmed: true,
          sourceSize: (w: 10, h: 10), spriteSourceSize: (x: 2, y: 3, w: 6, h: 6))
      ],
      pageWidth: 64, pageHeight: 64)
    let diagnostics = try validate(json, pageWidth: 64, pageHeight: 64)
    #expect(!diagnostics.hasErrors)
  }

  @Test("names must be unique across an atlas's pages")
  func duplicateNamesAcrossPagesAreRejected() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }

    for page in 1...2 {
      try directory.writePage("Test.\(page).pvr", width: 64, height: 64)
      let json = MapFixture.json(
        sprites: [MapFixture.Sprite("shared", x: 0, y: 0, w: 8, h: 8)],
        pageWidth: 64, pageHeight: 64,
        image: "Test.\(page).pvr", page: page)
      try directory.write(json, to: "Test.\(page).json")
    }

    let atlases = try AtlasLayout.load(paths: [directory.url])
    let diagnostics = AtlasValidator().validate(atlases[0])
    #expect(diagnostics.codes().contains("atlas.duplicate-name"))
  }

  @Test("a multi-page atlas with distinct names is valid")
  func multiPageAtlasPasses() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }

    for page in 1...2 {
      try directory.writePage("Test.\(page).pvr", width: 64, height: 64)
      let json = MapFixture.json(
        sprites: [MapFixture.Sprite("sprite\(page)", x: 0, y: 0, w: 60, h: 60)],
        pageWidth: 64, pageHeight: 64,
        image: "Test.\(page).pvr", page: page)
      try directory.write(json, to: "Test.\(page).json")
    }

    let atlases = try AtlasLayout.load(paths: [directory.url])
    #expect(atlases.count == 1)
    #expect(atlases[0].pages.count == 2)
    #expect(!AtlasValidator().validate(atlases[0]).hasErrors)
  }

  @Test("a gap in page numbering is caught")
  func pageGapIsCaught() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }

    for page in [1, 3] {
      try directory.writePage("Test.\(page).pvr", width: 64, height: 64)
      let json = MapFixture.json(
        sprites: [MapFixture.Sprite("sprite\(page)", x: 0, y: 0, w: 60, h: 60)],
        pageWidth: 64, pageHeight: 64,
        image: "Test.\(page).pvr", page: page)
      try directory.write(json, to: "Test.\(page).json")
    }

    let atlases = try AtlasLayout.load(paths: [directory.url])
    let diagnostics = AtlasValidator().validate(atlases[0])
    #expect(diagnostics.codes().contains("atlas.page-index"))
  }

  @Test("low coverage is a warning, never an error")
  func lowCoverageWarns() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
      pageWidth: 256, pageHeight: 256)
    let diagnostics = try validate(json, pageWidth: 256, pageHeight: 256)
    #expect(diagnostics.codes(.warning).contains("page.low-coverage"))
    #expect(!diagnostics.hasErrors)
  }

  @Test("without --sources, the checks that need artwork say they did not run")
  func missingSourcesIsStated() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 60, h: 60)],
      pageWidth: 64, pageHeight: 64)
    let diagnostics = try validate(json, pageWidth: 64, pageHeight: 64)
    #expect(diagnostics.codes(.note).contains("sources.not-checked"))
  }
}

@Suite("The validator on packed pages")
struct PackedPageValidationTests {
  /// Validates an atlas of one 64×64 page, which `alter` can damage first.
  private func validate(
    _ compression: PageCompression, mapFormat: PixelFormat? = nil, pixels: [UInt8]? = nil,
    premultiplied: Bool = true, sRGB: Bool = true, height: Int = 64,
    alter: (inout Data) -> Void = { _ in }
  ) throws -> [Diagnostic] {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }
    let name = AtlasLayout.pageFilename(atlas: "Test", page: 1, compression: compression)
    let page = try directory.writePage(
      name, width: 64, height: height, premultiplied: premultiplied, sRGB: sRGB, pixels: pixels,
      compression: compression)
    var data = try Data(contentsOf: page)
    alter(&data)
    try data.write(to: page)
    let map = try directory.write(
      MapFixture.json(
        sprites: [MapFixture.Sprite("a", x: 1, y: 1, w: 62, h: 62)],
        pageWidth: 64, pageHeight: 64, image: name, version: compression.contractVersion,
        format: (mapFormat ?? compression.format).rawValue),
      to: "Test.1.json")
    return try AtlasValidator().validate(AtlasLayout.load(paths: [map])[0])
  }

  @Test("a page in every form passes", arguments: PageCompression.allCases)
  func everyFormPasses(compression: PageCompression) throws {
    let diagnostics = try validate(compression)
    #expect(!diagnostics.hasErrors, "\(diagnostics.map(\.formatted))")
    // Where the pixels cannot be unpacked, a check of them is left out, and
    // that is said.
    #expect(
      diagnostics.codes(.note).contains("page.pixels-not-checked")
        == (compression == .lzfse && !LZFSE.isAvailable))
  }

  @Test("the header of a packed page is checked", arguments: [PageCompression.lzfse, .astc4x4])
  func headerIsChecked(compression: PageCompression) throws {
    #expect(try validate(compression, height: 60).codes().contains("page.size-mismatch"))
    #expect(try validate(compression, sRGB: false).codes().contains("page.color-space"))
    #expect(
      try validate(compression, premultiplied: false).codes().contains("page.straight-alpha"))
  }

  /// A loader picks what it does with the pixels by one of the two.
  @Test("a map that names another pixel format than the page has is caught")
  func formatMismatch() throws {
    #expect(try validate(.astc4x4, mapFormat: .rgba8888).codes(.error) == ["meta.format"])
    #expect(try validate(.lzfse, mapFormat: .astc4x4).codes(.error) == ["meta.format"])
  }

  /// The packed pixels end where the stream says, so a page can be a whole
  /// stream and still have too few of them.
  @Test("a page with fewer pixels than its header says is caught")
  func missingPixels() throws {
    let header = 8 + 67
    let diagnostics = try validate(.lzfse) { data in
      data = data.prefix(header) + LZFSE.plainBlock(Data(count: 64 * 63 * 4)) + data.suffix(4)
    }
    #expect(diagnostics.codes(.error) == ["page.truncated"])
    #expect(diagnostics.first(code: "page.truncated")?.message.contains("16128") == true)
    #expect(try validate(.none) { $0.removeLast() }.codes(.error) == ["page.truncated"])
  }

  @Test("a page whose stream ends early is unreadable")
  func cutStream() throws {
    let diagnostics = try validate(.astc4x4) { $0.removeLast(100) }
    #expect(diagnostics.codes(.error) == ["page.unreadable"])
  }

  /// Blocks are close to the pixels that went in, so a colour in them can be a
  /// little above its alpha in the best of pages.
  @Test("straight alpha is found in packed RGBA pixels, and not looked for in blocks")
  func straightAlphaPixels() throws {
    let straight = TemporaryDirectory.rampPixels(width: 64, height: 64, premultiplied: false)
    if LZFSE.isAvailable {
      #expect(
        try validate(.lzfse, pixels: straight).codes(.error) == ["page.pixels-not-premultiplied"])
    }
    #expect(try !validate(.astc4x4, pixels: Array(straight.suffix(4096))).hasErrors)
  }
}

@Suite("Source drift")
struct SourceDigestTests {
  @Test("a digest changes when any source byte changes")
  func digestTracksContent() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }

    try directory.write("one", to: "art/a.png")
    try directory.write("two", to: "art/b.png")
    let art = directory.file("art")

    let first = try SourceDigest.compute(forDirectory: art)
    #expect(first.hasPrefix("sha256:"))
    #expect(try SourceDigest.compute(forDirectory: art) == first)

    try directory.write("two!", to: "art/b.png")
    #expect(try SourceDigest.compute(forDirectory: art) != first)
  }

  @Test("a digest changes when a sprite is added or renamed")
  func digestTracksNames() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }
    try directory.write("one", to: "art/a.png")
    let art = directory.file("art")
    let before = try SourceDigest.compute(forDirectory: art)

    try directory.write("one", to: "art/c.png")
    let afterAdd = try SourceDigest.compute(forDirectory: art)
    #expect(afterAdd != before)

    try FileManager.default.removeItem(at: directory.file("art/c.png"))
    try directory.write("one", to: "art/renamed.png")
    #expect(try SourceDigest.compute(forDirectory: art) != afterAdd)
  }

  /// An atlas packed with other options is another atlas.
  @Test("a digest changes with the settings beside the artwork, and only then")
  func digestTracksSettings() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }
    try directory.write("one", to: "art/a.png")
    let art = directory.file("art")
    let without = try SourceDigest.compute(forDirectory: art)

    try directory.write("{}", to: "art/notes.json")
    #expect(try SourceDigest.compute(forDirectory: art) == without)
    try directory.write(#"{"rotate": true}"#, to: "art/atlaspack.json")
    let rotated = try SourceDigest.compute(forDirectory: art)
    #expect(rotated != without)
    try directory.write(#"{"trim": true}"#, to: "art/atlaspack.json")
    #expect(try SourceDigest.compute(forDirectory: art) != rotated)
  }

  /// A `.DS_Store` must not be able to invalidate an atlas.
  @Test("non-image files do not affect the digest")
  func ignoresNonImages() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }
    try directory.write("one", to: "art/a.png")
    let art = directory.file("art")
    let before = try SourceDigest.compute(forDirectory: art)

    try directory.write("junk", to: "art/notes.txt")
    #expect(try SourceDigest.compute(forDirectory: art) == before)
  }

  @Test("sprites in subdirectories keep their relative names")
  func subdirectoriesBecomePaths() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }
    try directory.write("x", to: "art/ui/button.png")
    let sources = try SourceDigest.sources(in: directory.file("art"))
    #expect(sources.map(\.name) == ["ui/button"])
  }

  @Test("two files naming the same sprite are an error")
  func extensionCollisionIsRejected() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }
    try directory.write("x", to: "art/hero.png")
    try directory.write("y", to: "art/hero.jpg")
    #expect(throws: ContractError.self) {
      try SourceDigest.sources(in: directory.file("art"))
    }
  }

  @Test("drift between artwork and a committed atlas is reported")
  func driftIsReported() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }
    try directory.write("original", to: "art/a.png")
    let art = directory.file("art")
    let digest = try SourceDigest.compute(forDirectory: art)

    try directory.writePage("Test.1.pvr", width: 64, height: 64)
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 60, h: 60)],
      pageWidth: 64, pageHeight: 64, digest: digest)
    let mapURL = try directory.write(json, to: "Test.1.json")

    let atlases = try AtlasLayout.load(paths: [mapURL])
    let clean = AtlasValidator().validate(atlases[0], sourcesDirectory: art)
    #expect(!clean.codes().contains("sources.drift"))

    try directory.write("edited", to: "art/a.png")
    let dirty = AtlasValidator().validate(atlases[0], sourcesDirectory: art)
    #expect(dirty.codes().contains("sources.drift"))
  }

  @Test("an atlas with no digest says drift cannot be detected")
  func absentDigestWarns() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }
    try directory.write("original", to: "art/a.png")
    try directory.writePage("Test.1.pvr", width: 64, height: 64)
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 60, h: 60)],
      pageWidth: 64, pageHeight: 64, digest: nil)
    let mapURL = try directory.write(json, to: "Test.1.json")

    let atlases = try AtlasLayout.load(paths: [mapURL])
    let diagnostics = AtlasValidator().validate(
      atlases[0], sourcesDirectory: directory.file("art"))
    #expect(diagnostics.codes(.warning).contains("sources.no-digest"))
  }
}
