// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import AtlasPackCore
import Foundation

/// Emits the Swift enum naming every sprite in an atlas.
///
/// `pack` runs this implicitly; the standalone subcommand covers the maps
/// `pack` did not write — which is the whole TexturePacker path. Portable, so
/// CI can regenerate and diff it.
enum NamesCommand {
  static let spec = CommandSpec(
    name: "names",
    summary: "Write the Swift enum that names an atlas's sprites, or check it.",
    usage: ["names <map-or-dir>... [--out <file.swift|dir>] [--check] [options]"],
    details: """
      A directory stands for every atlas in it, and the map of one page for the
      whole atlas it belongs to: the enum names the sprites of all its pages.
      """,
    options: [
      OptionSpec(
        "out", "path",
        "The file to write, or the directory for <Atlas>Sprite.swift\n"
          + "(default: beside the maps)."),
      OptionSpec(
        "check", nil,
        "Write nothing; exit 1 when the file does not name the sprites\nof the maps."),
      OptionSpec("name", "atlas", "The atlas's name (default: from the maps' file names)."),
      OptionSpec("access", "level", "The enum's access level (default public)."),
      .quiet,
    ])

  @Sendable static func run(_ arguments: Arguments) throws -> Int32 {
    Output.quiet = arguments.has("quiet")

    guard !arguments.positionals.isEmpty else {
      throw Arguments.UsageError("names needs at least one map file or directory")
    }

    let paths = arguments.positionals.map { URL(fileURLWithPath: $0) }
    let atlases = try AtlasLayout.load(paths: paths)
    let outDirectory = try directory(arguments.string("out"), create: !arguments.has("check"))
    guard atlases.count == 1 || arguments.string("out") == nil || outDirectory != nil else {
      throw Arguments.UsageError(
        """
        \(atlases.count) atlases were found but --out names a single file. \
        Pass one atlas's maps, or a directory for --out.
        """)
    }

    let generator = NameEnumGenerator(
      accessLevel: arguments.string("access", default: "public"))
    var mismatches = 0

    for atlas in atlases {
      let name = arguments.string("name") ?? atlas.name
      let source = try generator.generate(
        atlasName: name,
        spriteNames: atlas.pages.flatMap { $0.map.names })

      let file = AtlasLayout.namesFilename(atlas: name)
      let outputURL =
        outDirectory?.appendingPathComponent(file)
        ?? arguments.url("out")
        ?? atlas.pages[0].mapURL.deletingLastPathComponent().appendingPathComponent(file)

      // --check is the CI mode: report drift, change nothing. The comment
      // header is not compared, so a release that rewords it leaves the
      // files written by earlier releases up to date.
      if arguments.has("check") {
        let existing = try? String(contentsOf: outputURL, encoding: .utf8)
        let upToDate =
          existing.map {
            NameEnumGenerator.declarationsMatch(existing: $0, generated: source)
          } ?? false
        if !upToDate {
          mismatches += 1
          Output.error(
            """
            \(outputURL.lastPathComponent) is out of date with \
            \(atlas.name)'s maps — regenerate it.
            """)
        } else {
          Output.info("\(outputURL.lastPathComponent) is up to date")
        }
        continue
      }

      let changed = try writeIfChanged(Data(source.utf8), to: outputURL)
      Output.info(
        "\(changed ? "wrote" : "unchanged") \(outputURL.lastPathComponent) "
          + "— \(atlas.pages.reduce(0) { $0 + $1.map.entries.count }) cases")
    }

    return mismatches > 0 ? 1 : 0
  }

  /// `--out` as a directory: one that exists, or a path that ends in a slash.
  private static func directory(_ path: String?, create: Bool) throws -> URL? {
    guard let path else { return nil }
    let url = URL(fileURLWithPath: path)
    if path.hasSuffix("/"), create { try FileManager.default.ensureDirectory(at: url) }
    var isDirectory: ObjCBool = false
    let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
    return path.hasSuffix("/") || (exists && isDirectory.boolValue) ? url : nil
  }
}
