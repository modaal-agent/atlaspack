// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import AtlasPackCore
import Foundation

#if canImport(ImageIO)
  import AtlasPackImaging
#endif

/// Brings another producer's output onto the contract.
///
/// Every non-`pack` path ends at a page plus a map, so this is the main road
/// rather than a fallback: TexturePacker, free-tex-packer and Aseprite all
/// produce PNG + JSON (hash), and all three take the same two steps from here.
/// Premultiplication, sRGB tagging and orientation metadata live here, in one
/// place that is tested, instead of in each producer's settings dialog.
enum ConvertCommand {
  static let spec = CommandSpec(
    name: "convert",
    summary: "Bring another packer's page and map onto the contract.",
    usage: [
      "convert --map <file> --page <file> --out <dir> [options]",
      "convert --page <file> --out <out.pvr.lzfse|out.pvr|out.png> [options]",
      "convert --map <file> --out <map.json> [options]",
    ],
    details: """
      For the output of TexturePacker, free-tex-packer and Aseprite: premultiplies
      the page into a PVR, normalizes the map, stamps the contract's metadata and
      writes the name enum.

      A page alone becomes a page of the contract, or a .png to look at.

      An export of several pages takes one call per page, --page-index 1, 2, …;
      each call checks its page, and the enum names the sprites of every page in
      --out. Run `atlaspack verify` on --out after the last one.
      """,
    options: [
      OptionSpec("map", "file", "The export's map: .json (hash) or an APPL .plist."),
      OptionSpec(
        "page", "file",
        "The export's page: .png, or a .pvr that is premultiplied sRGB.\n"
          + "Without --map also a page of this tool, .pvr or .pvr.lzfse."),
      OptionSpec("out", "path", "The directory, or with one input the file, to write. Required."),
      OptionSpec("page-index", "n", "The number of this page in the atlas (default 1)."),
      OptionSpec("name", "atlas", "The atlas's name (default: the map's file name)."),
      OptionSpec(
        "sources", "dir",
        "The artwork, e.g. Art/<Atlas>. Records its digest, which\n"
          + "`verify --sources` compares, and reads the compression that\n"
          + "its \(PackSettings.filename) names."),
      OptionSpec("names-out", "dir", "Where the name enum goes (default: --out)."),
      OptionSpec("no-names", nil, "Write no name enum."),
      .compression,
      .quiet,
    ])

  @Sendable static func run(_ arguments: Arguments) throws -> Int32 {
    Output.quiet = arguments.has("quiet")

    let mapPath = arguments.url("map")
    let pagePath = arguments.url("page")
    let outPath = try arguments.requiredURL("out")

    switch (mapPath, pagePath) {
    case (nil, nil):
      throw Arguments.UsageError("convert needs --map, --page, or both")
    case (nil, .some(let page)):
      try PlatformSupport.requireImaging("convert")
      return try convertPageOnly(from: page, to: outPath, compression: arguments.compression())
    case (.some(let map), nil):
      return try convertMapOnly(from: map, to: outPath, arguments: arguments)
    case (.some(let map), .some(let page)):
      try PlatformSupport.requireImaging("convert")
      return try convertAtlas(map: map, page: page, out: outPath, arguments: arguments)
    }
  }

  // MARK: - Page only

  private static func convertPageOnly(
    from input: URL, to output: URL, compression: PageCompression?
  ) throws -> Int32 {
    #if canImport(ImageIO)
      let page = try PageConverter.Source(contentsOf: input)
      let name = output.lastPathComponent
      if output.pathExtension.lowercased() == "png" {
        try page.image().writePNG(to: output)
        Output.info("\(input.lastPathComponent) → \(name) (\(page.size.description))")
        return 0
      }
      // The file's name says whether the page is packed.
      let compression =
        compression ?? (output.pathExtension.lowercased() == "pvr" ? .none : .lzfse)
      guard name.lowercased().hasSuffix("." + compression.fileExtension) else {
        throw Arguments.UsageError(
          """
          --out must end in .png, .pvr.lzfse, or .pvr with the compression none, \
          got '\(name)'
          """)
      }
      let data = try page.encoded(compression)
      try data.write(to: output, options: .atomic)
      Output.info(
        "\(input.lastPathComponent) → \(name) (\(page.size.description), premultiplied sRGB "
          + "\(compression.format.rawValue), \(Output.formatBytes(data.count)))")
      return 0
    #else
      _ = (input, output, compression)
      return 1
    #endif
  }

  // MARK: - Map only

  private static func convertMapOnly(
    from input: URL, to output: URL, arguments: Arguments
  ) throws -> Int32 {
    let atlasName =
      arguments.string("name") ?? input.deletingPathExtension().lastPathComponent
    let loaded = try loadSourceMaps(from: input, atlasName: atlasName)
    Output.report(loaded.diagnostics)

    guard loaded.maps.count == 1 else {
      throw ContractError(
        input.lastPathComponent,
        """
        describes \(loaded.maps.count) pages, so it cannot become one map file. \
        Convert each page with --page-index.
        """)
    }
    var map = loaded.maps[0]
    map.meta.image = AtlasLayout.pageFilename(
      atlas: atlasName, page: try arguments.int("page-index", default: 1),
      compression: try arguments.compression() ?? .none)
    try writeIfChanged(map.encoded(), to: output)
    Output.info(
      "\(input.lastPathComponent) → \(output.lastPathComponent) "
        + "(\(map.entries.count) sprites)")
    Output.info(
      "note: no page was given, so nothing was premultiplied and no sourceDigest "
        + "was recorded. Pass --page and --sources to produce committed artifacts.")
    return 0
  }

  // MARK: - The whole atlas

  private static func convertAtlas(
    map mapURL: URL, page pageURL: URL, out: URL, arguments: Arguments
  ) throws -> Int32 {
    #if canImport(ImageIO)
      let atlasName =
        arguments.string("name") ?? mapURL.deletingPathExtension().lastPathComponent
      let pageIndex = try arguments.int("page-index", default: 1)

      let loaded = try loadSourceMaps(from: mapURL, atlasName: atlasName)
      Output.report(loaded.diagnostics)
      guard loaded.maps.count == 1 else {
        throw ContractError(
          mapURL.lastPathComponent,
          """
          describes \(loaded.maps.count) pages but only one --page was given. \
          Convert each page separately with --page and --page-index.
          """)
      }
      var map = loaded.maps[0]

      let page = try PageConverter.Source(
        contentsOf: pageURL, isOfContract: map.meta.modaal != nil)
      guard page.size == map.meta.size else {
        throw ContractError(
          "",
          """
          the map says the page is \(map.meta.size.description) but \
          \(pageURL.lastPathComponent) is \(page.size.description). They are not \
          a matching pair.
          """)
      }

      var digest: String?
      var settings: PackSettings?
      if let sourcesDirectory = arguments.url("sources") {
        digest = try SourceDigest.compute(forDirectory: sourcesDirectory)
        settings = try PackSettings(ofSources: sourcesDirectory)
      }

      try FileManager.default.ensureDirectory(at: out)
      let compression = try arguments.compression(settings, in: out)
      let outPageURL = out.appendingPathComponent(
        AtlasLayout.pageFilename(atlas: atlasName, page: pageIndex, compression: compression))
      let outMapURL = out.appendingPathComponent(
        AtlasLayout.mapFilename(atlas: atlasName, page: pageIndex))
      let data = try page.encoded(compression)
      try writeIfChanged(data, to: outPageURL)

      map.meta.app = ContractVersion.writerName
      map.meta.version = compression.contractVersion
      map.meta.image = outPageURL.lastPathComponent
      map.meta.format = compression.format.rawValue
      map.meta.modaal = ModaalMeta(
        premultiplied: true,
        colorSpace: "sRGB",
        sourceDigest: digest,
        page: pageIndex,
        atlas: atlasName)
      try writeIfChanged(map.encoded(), to: outMapURL)

      Output.info(
        """
        converted \(map.entries.count) sprites \
        (\(map.entries.filter { $0.frame.rotated }.count) rotated, \
        \(map.entries.filter { $0.frame.trimmed }.count) trimmed)
          \(outPageURL.lastPathComponent) — \(page.size.description), \
        \(Output.formatBytes(data.count)), \(Output.formatBytes(page.size.area * 4)) decoded
          \(outMapURL.lastPathComponent)
        """)
      try removeStalePages(
        ofAtlas: atlasName, page: pageIndex,
        written: [outPageURL.lastPathComponent, outMapURL.lastPathComponent], in: out)

      let atlas = try AtlasLayout.load(paths: [outMapURL])[0]
      if !arguments.has("no-names") {
        // Every page in the directory, so the last call leaves the whole enum.
        // A page from an earlier export can share names with this one until its
        // own call replaces it, hence the set.
        let names = Set(atlas.pages.flatMap(\.map.names))
        try writeNames(
          NameEnumGenerator().generate(atlasName: atlasName, spriteNames: Array(names)),
          atlas: atlasName, to: arguments.url("names-out") ?? out)
      }

      if digest == nil {
        Output.info(
          "note: no --sources given, so no sourceDigest was recorded and drift "
            + "between the artwork and this page cannot be detected later.")
      }

      // This page alone: the others can still be those of an earlier export.
      var options = ValidationOptions()
      options.isWholeAtlas = false
      let converted = AtlasDocument(
        name: atlasName, pages: atlas.pages.filter { $0.index == pageIndex })
      let diagnostics = AtlasValidator(options: options).validate(
        converted, sourcesDirectory: arguments.url("sources"), probe: ImageIOSpriteProbe())
      if Output.report(diagnostics, header: "verify:") { return 1 }
      return 0
    #else
      _ = (mapURL, pageURL, out, arguments)
      return 1
    #endif
  }

  // MARK: - Input

  private static func loadSourceMaps(
    from url: URL, atlasName: String
  ) throws -> (maps: [AtlasMap], diagnostics: [Diagnostic]) {
    switch url.pathExtension.lowercased() {
    case "plist":
      let pages = try PlistMapConverter.convert(plistAt: url, atlasName: atlasName)
      return (pages.map(\.map), pages.flatMap(\.diagnostics))
    case "json":
      let data = try Data(contentsOf: url)
      do {
        return ([try AtlasMap.decode(data)], [])
      } catch let error as ContractError {
        throw ContractError(url.lastPathComponent, error.description)
      }
    default:
      throw Arguments.UsageError(
        "--map must be a .json (hash) export or an APPL .plist, got "
          + "'\(url.lastPathComponent)'")
    }
  }
}
