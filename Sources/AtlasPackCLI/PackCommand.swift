// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import AtlasPackCore
import Foundation

#if canImport(ImageIO)
  import AtlasPackImaging
#endif

enum PackCommand {
  static let spec = CommandSpec(
    name: "pack",
    summary: "Pack a directory of sprites into pages, maps and a name enum.",
    usage: ["pack <sources-dir> --out <dir> [options]"],
    details: """
      Writes <Atlas>.<n>.pvr.lzfse and <Atlas>.<n>.json for the pages 1, 2, …,
      and <Atlas>Sprite.swift, which names the sprites of all of them.

      An atlas takes as many pages as its artwork needs, and all of them load
      together: pack artwork that is never on screen at the same time as separate
      atlases. Pages of an earlier run that this one does not need are removed.

      \(PackSettings.filename) in <sources-dir> holds options of its atlas under the
      same names, e.g. {"rotate": true, "padding": 4}. It takes
      \(PackSettings.names.joined(separator: ", ")).
      The command line overrides it.
      """,
    options: [
      OptionSpec("out", "dir", "Where the pages and maps go. Required."),
      OptionSpec("names-out", "dir", "Where the name enum goes (default: --out)."),
      OptionSpec("no-names", nil, "Write no name enum."),
      OptionSpec(
        "name", "atlas", "The atlas's name (default: the name of <sources-dir>)."),
      OptionSpec(
        "max-size", "n",
        "The longest side of a page in pixels (default 4096, at most\n64 MiB decoded)."),
      OptionSpec(
        "max-pages", "n", "Fail when the artwork needs more pages (default: no limit)."),
      OptionSpec(
        "padding", "n", "Pixels between sprites, at least twice --extrude (default 2)."),
      OptionSpec(
        "extrude", "n",
        "Edge pixels repeated around each sprite, against bleeding\n(default 1)."),
      OptionSpec(
        "border", "n", "Pixels between the sprites and the page's edge (default 1)."),
      OptionSpec(
        "rotate", nil,
        "Lay sprites on their side where that makes a page smaller.\nThe loader has to turn them back."),
      OptionSpec(
        "trim", nil,
        "Leave out the transparent margin of each sprite. The loader\nhas to put the rest in its place."),
      .compression,
      .quiet,
    ])

  @Sendable static func run(_ arguments: Arguments) throws -> Int32 {
    Output.quiet = arguments.has("quiet")
    try PlatformSupport.requireImaging("pack")

    guard let sourcePath = arguments.positionals.first else {
      throw Arguments.UsageError("pack needs a sources directory")
    }
    guard arguments.positionals.count == 1 else {
      throw Arguments.UsageError(
        "pack takes one sources directory, got \(arguments.positionals.count)")
    }
    let sourcesDirectory = URL(fileURLWithPath: sourcePath)
    let outputDirectory = try arguments.requiredURL("out")
    let atlasName =
      arguments.string("name")
      ?? sourcesDirectory.standardizedFileURL.lastPathComponent

    #if canImport(ImageIO)
      let settings = try PackSettings(ofSources: sourcesDirectory)
      var options = PackOptions()
      options.maxPageDimension =
        try arguments.int("max-size") ?? settings.maxSize ?? options.maxPageDimension
      options.maxPages = try arguments.int("max-pages") ?? settings.maxPages
      options.padding = try arguments.int("padding") ?? settings.padding ?? options.padding
      options.extrude = try arguments.int("extrude") ?? settings.extrude ?? options.extrude
      options.border = try arguments.int("border") ?? settings.border ?? options.border
      options.rotate = arguments.has("rotate") || (settings.rotate ?? options.rotate)
      options.trim = arguments.has("trim") || (settings.trim ?? options.trim)
      options.compression = try arguments.compression(settings, in: outputDirectory)

      let result = try AtlasPacker(options: options).pack(
        sourcesDirectory: sourcesDirectory, atlasName: atlasName)
      let pageCount = result.pages.count

      // The enum comes out of the same run as the pages, so `pack`'s own output
      // can never ship a stale one. It is made before the first file is
      // written: names it cannot tell apart are refused with the directory as
      // it was.
      let names =
        arguments.has("no-names")
        ? nil
        : try NameEnumGenerator().generate(
          atlasName: atlasName, spriteNames: result.spriteNames)

      try FileManager.default.ensureDirectory(at: outputDirectory)
      Output.info(
        """
        packed \(result.spriteNames.count) sprites into \
        \(pageCount) page\(pageCount == 1 ? "" : "s") \
        (\(String(format: "%.1f", result.coverage * 100))% covered, \
        \(Output.formatBytes(result.decodedBytes)) decoded)\
        \(options.rotate ? ", \(result.rotatedCount) rotated" : "")\
        \(options.trim ? ", \(result.trimmedCount) trimmed" : "")
        """)
      var written: Set<String> = []
      for (offset, page) in result.pages.enumerated() {
        let pageFile = page.map.meta.image
        let mapFile = AtlasLayout.mapFilename(atlas: atlasName, page: offset + 1)
        let data = try PageConverter.encode(page.image, options.compression)
        try writeIfChanged(data, to: outputDirectory.appendingPathComponent(pageFile))
        try writeIfChanged(
          page.map.encoded(), to: outputDirectory.appendingPathComponent(mapFile))
        written.formUnion([pageFile, mapFile])
        let count = page.map.entries.count
        Output.info(
          "  \(pageFile), \(mapFile) — \(page.map.meta.size.description), "
            + "\(count) sprite\(count == 1 ? "" : "s"), \(Output.formatBytes(data.count))")
      }
      try removeStalePages(ofAtlas: atlasName, written: written, in: outputDirectory)

      if let names {
        try writeNames(
          names, atlas: atlasName, to: arguments.url("names-out") ?? outputDirectory)
      }

      // Check our own output against the same rules everyone else's is held to.
      let atlas = try AtlasLayout.load(paths: [
        outputDirectory.appendingPathComponent(AtlasLayout.mapFilename(atlas: atlasName, page: 1))
      ])
      var validationOptions = ValidationOptions()
      validationOptions.maxPageDimension = options.maxPageDimension
      let diagnostics = AtlasValidator(options: validationOptions).validate(
        atlas[0], sourcesDirectory: sourcesDirectory, probe: ImageIOSpriteProbe())
      if Output.report(diagnostics, header: "verify:") {
        Output.error("the packed atlas does not satisfy the contract — this is a bug")
        return 1
      }
      return 0
    #else
      _ = (outputDirectory, atlasName)
      return 1
    #endif
  }
}
