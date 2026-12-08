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
  static let known: Set<String> = ["out", "name", "access", "quiet", "check"]

  static func run(_ raw: [String]) throws -> Int32 {
    let arguments = try Arguments(raw, booleanFlags: ["quiet", "check"])
    try arguments.rejectUnknown(known)
    Output.quiet = arguments.has("quiet")

    guard !arguments.positionals.isEmpty else {
      throw Arguments.UsageError("names needs at least one map file or directory")
    }

    let paths = arguments.positionals.map { URL(fileURLWithPath: $0) }
    let atlases = try AtlasLayout.load(paths: paths)
    guard atlases.count == 1 || arguments.string("out") == nil else {
      throw Arguments.UsageError(
        """
        \(atlases.count) atlases were found but --out names a single file. \
        Pass one atlas's maps, or drop --out to write next to each map.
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

      let outputURL =
        arguments.url("out")
        ?? atlas.pages[0].mapURL.deletingLastPathComponent()
          .appendingPathComponent(AtlasLayout.namesFilename(atlas: name))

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
}
