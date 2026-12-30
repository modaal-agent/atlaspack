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
    summary: "Pack a directory of sprites into a page, a map and a name enum.",
    usage: ["pack <sources-dir> --out <dir> [options]"],
    details: """
      Writes <Atlas>.1.pvr, <Atlas>.1.json and <Atlas>Sprite.swift. No sprite is
      rotated or trimmed, and the artwork has to fit one page.
      """,
    options: [
      OptionSpec("out", "dir", "Where the files go. Required."),
      OptionSpec("no-names", nil, "Write no name enum."),
      OptionSpec(
        "name", "atlas", "The atlas's name (default: the name of <sources-dir>)."),
      OptionSpec(
        "max-size", "n",
        "The longest side of a page in pixels (default 4096, at most\n64 MiB decoded)."),
      OptionSpec(
        "padding", "n", "Pixels between sprites, at least twice --extrude (default 2)."),
      OptionSpec(
        "extrude", "n",
        "Edge pixels repeated around each sprite, against bleeding\n(default 1)."),
      OptionSpec(
        "border", "n", "Pixels between the sprites and the page's edge (default 1)."),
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
      var options = PackOptions()
      options.maxPageDimension = try arguments.int("max-size", default: options.maxPageDimension)
      options.padding = try arguments.int("padding", default: options.padding)
      options.extrude = try arguments.int("extrude", default: options.extrude)
      options.border = try arguments.int("border", default: options.border)

      let result = try AtlasPacker(options: options).pack(
        sourcesDirectory: sourcesDirectory, atlasName: atlasName)

      try FileManager.default.ensureDirectory(at: outputDirectory)
      let pageURL = outputDirectory.appendingPathComponent(result.map.meta.image)
      let mapURL = outputDirectory.appendingPathComponent(
        AtlasLayout.mapFilename(atlas: atlasName, page: 1))

      let pageData = try PVR.encode(
        pixels: result.page.pixels,
        width: result.page.width,
        height: result.page.height)
      try writeIfChanged(pageData, to: pageURL)
      try writeIfChanged(result.map.encoded(), to: mapURL)

      Output.info(
        """
        packed \(result.map.entries.count) sprites into \
        \(result.map.meta.size.description) \
        (\(String(format: "%.1f", result.coverage * 100))% covered, \
        \(Output.formatBytes(result.map.meta.size.area * 4)) decoded)
          \(pageURL.lastPathComponent)
          \(mapURL.lastPathComponent)
        """)

      // The enum comes out of the same run as the page, so `pack`'s own output
      // can never ship a stale one.
      if !arguments.has("no-names") {
        let namesURL = outputDirectory.appendingPathComponent(
          AtlasLayout.namesFilename(atlas: atlasName))
        let source = try NameEnumGenerator().generate(
          atlasName: atlasName, spriteNames: result.map.names)
        try writeIfChanged(Data(source.utf8), to: namesURL)
        Output.info("  \(namesURL.lastPathComponent)")
      }

      // Check our own output against the same rules everyone else's is held to.
      let atlas = try AtlasLayout.load(paths: [mapURL])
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
