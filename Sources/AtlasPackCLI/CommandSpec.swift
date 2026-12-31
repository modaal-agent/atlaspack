// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// One option of a subcommand.
struct OptionSpec: Sendable {
  var name: String
  /// What its value stands for in the help; nil for a flag, which takes none.
  var value: String?
  var help: String

  init(_ name: String, _ value: String? = nil, _ help: String) {
    self.name = name
    self.value = value
    self.help = help
  }

  static let quiet = OptionSpec("quiet", nil, "Print warnings and errors only.")

  static let compression = OptionSpec(
    "compression", "form",
    """
    How the pages are stored. lzfse packs their pixels without
    a loss. astc4x4 is about half as large, and changes the
    picture a little. none leaves the pixels as they are.
    Default: lzfse, or none in a directory whose pages are
    all .pvr files.
    """)
}

/// What a subcommand takes and what its help says.
///
/// The parser and the help read the same rows, so every option a subcommand
/// takes is in its help.
struct CommandSpec: Sendable {
  var name: String
  /// One sentence for the general help.
  var summary: String
  /// The ways to call it, without the tool's name.
  var usage: [String]
  /// What it writes or checks, in the lines the help prints.
  var details: String
  var options: [OptionSpec]

  var help: String {
    let left = options.map { "--\($0.name)" + ($0.value.map { " <\($0)>" } ?? "") }
    let width = (left.map(\.count).max() ?? 0) + 2
    let rows = zip(left, options).map { spelling, option in
      Self.row(spelling, option.help, width: width)
    }
    return """
      atlaspack \(name) — \(summary)

      USAGE
      \(usage.map { "  atlaspack \($0)" }.joined(separator: "\n"))

      \(details)

      OPTIONS
      \(rows.joined(separator: "\n"))
      """
  }

  /// A two-column line; further lines of `text` start in the second column.
  static func row(_ name: String, _ text: String, width: Int) -> String {
    let indent = "\n" + String(repeating: " ", count: width + 2)
    return "  " + name.padding(toLength: width, withPad: " ", startingAt: 0)
      + text.split(separator: "\n").joined(separator: indent)
  }
}
