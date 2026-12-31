// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import AtlasPackCore
import Foundation

#if canImport(ImageIO)
  import AtlasPackImaging
#endif

/// The validator, and the subcommand a project's checks call.
///
/// It takes **artifacts only** — maps, pages, and the sprites in `Art/<Atlas>/`.
/// It never reads a packer project file: a project frequently will not have
/// one, and a `.tps` has been measured disagreeing with the export sitting
/// beside it. Everything checked here is checked against what was actually
/// produced.
enum VerifyCommand {
  static let spec = CommandSpec(
    name: "verify",
    summary: "Check atlases against the contract and against their artwork.",
    usage: ["verify <map-or-dir>... [--sources <dir>] [options]"],
    details: """
      A directory stands for every atlas in it, and the map of one page for the
      whole atlas it belongs to. Exits 1 on an error.
      """,
    options: [
      OptionSpec(
        "sources", "dir",
        "The artwork of one atlas, e.g. Art/<Atlas>. With several atlases\n"
          + "it is compared with the one of the directory's name."),
      OptionSpec(
        "max-size", "n",
        "The longest side a page may have (default: that of\n"
          + "\(PackSettings.filename) in --sources, or 4096)."),
      OptionSpec(
        "min-coverage", "x",
        "Warn below this fraction of a page covered by sprites\n(default 0.6)."),
      OptionSpec("strict", nil, "Exit 1 on a warning too."),
      OptionSpec(
        "allow-raw", nil, "Accept another packer's export, before `convert`."),
      .quiet,
    ])

  @Sendable static func run(_ arguments: Arguments) throws -> Int32 {
    Output.quiet = arguments.has("quiet")

    guard !arguments.positionals.isEmpty else {
      throw Arguments.UsageError("verify needs at least one map file or directory")
    }

    var options = ValidationOptions()
    let maxSize = try arguments.int("max-size")
    // `--allow-raw` checks a producer's export before conversion, where no
    // meta.modaal block exists yet.
    options.requireModaalMeta = !arguments.has("allow-raw")
    options.lowCoverageWarning = try arguments.double(
      "min-coverage", default: options.lowCoverageWarning)

    let paths = arguments.positionals.map { URL(fileURLWithPath: $0) }
    let atlases = try AtlasLayout.load(paths: paths)
    let sources = arguments.url("sources")
    let sourcesOwner = try sources.map { try owner(of: $0, among: atlases) }

    var errorCount = 0
    var warningCount = 0

    for atlas in atlases {
      let sourcesDirectory = atlas.name == sourcesOwner ? sources : nil
      var options = options
      options.maxPageDimension = try maxSize
        ?? sourcesDirectory.flatMap { try PackSettings(ofSources: $0).maxSize }
        ?? options.maxPageDimension
      let validator = AtlasValidator(options: options)
      var diagnostics: [Diagnostic]
      #if canImport(ImageIO)
        diagnostics = validator.validate(
          atlas, sourcesDirectory: sourcesDirectory, probe: ImageIOSpriteProbe())
      #else
        diagnostics = validator.validate(
          atlas, sourcesDirectory: sourcesDirectory, probe: HeaderOnlySpriteProbe())
      #endif

      if let sourcesOwner, sourcesDirectory == nil {
        diagnostics.removeAll { $0.code == "sources.not-checked" }
        diagnostics.append(
          .note(
            "sources.not-checked",
            "not compared with artwork: --sources is that of '\(sourcesOwner)'"))
      }

      let spriteCount = atlas.pages.reduce(0) { $0 + $1.map.entries.count }
      let decodedBytes = atlas.pages.reduce(0) { $0 + $1.map.meta.size.area * 4 }
      let header = """
        \(atlas.name): \(atlas.pages.count) page\(atlas.pages.count == 1 ? "" : "s"), \
        \(spriteCount) sprites, \(Output.formatBytes(decodedBytes)) resident
        """
      Output.info(header)
      Output.report(diagnostics)

      errorCount += diagnostics.errorCount
      warningCount += diagnostics.warningCount
    }

    if errorCount > 0 {
      Output.error(
        "\(errorCount) error\(errorCount == 1 ? "" : "s") across "
          + "\(atlases.count) atlas\(atlases.count == 1 ? "" : "es")")
      return 1
    }
    if warningCount > 0, arguments.has("strict") {
      Output.error("\(warningCount) warning(s), and --strict was given")
      return 1
    }
    Output.info(
      "ok — \(atlases.count) atlas\(atlases.count == 1 ? " satisfies" : "es satisfy") "
        + "the contract"
        + (warningCount > 0 ? ", \(warningCount) warning(s)" : ""))
    return 0
  }

  /// The atlas whose artwork a directory holds: the only one there is, else the
  /// one of the directory's name, which `pack` gives an atlas unless told
  /// another.
  private static func owner(of sources: URL, among atlases: [AtlasDocument]) throws -> String {
    if atlases.count == 1 { return atlases[0].name }
    let name = sources.standardizedFileURL.lastPathComponent
    guard atlases.contains(where: { $0.name == name }) else {
      throw Arguments.UsageError(
        """
        --sources holds the artwork of one atlas, and none of the \(atlases.count) \
        given is called '\(name)': \(atlases.map(\.name).joined(separator: ", ")). \
        Pass that atlas's map in place of the directory.
        """)
    }
    return name
  }
}
