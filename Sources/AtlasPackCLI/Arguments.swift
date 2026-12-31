// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// A very small argument reader.
///
/// swift-argument-parser would be the obvious dependency, and it is a good one
/// — but scaffolded projects take this package by URL and pre-warm it from
/// their run script, so every dependency is a clone and a compile on somebody's
/// first build of a fresh checkout. The surface here is four subcommands and a
/// dozen options; that is not worth a package.
struct Arguments {
  private(set) var positionals: [String] = []
  private var values: [String: String] = [:]
  private var present: Set<String> = []

  struct UsageError: Error, CustomStringConvertible {
    var description: String
    init(_ description: String) { self.description = description }
  }

  /// Reads `--option value`, `--option=value` and `--flag`; everything else is
  /// a positional. An option the subcommand does not take is an error, so a
  /// typo is not silence.
  init(_ raw: [String], for command: CommandSpec) throws {
    var index = 0
    while index < raw.count {
      let token = raw[index]
      index += 1
      guard token.hasPrefix("-"), token != "-" else {
        positionals.append(token)
        continue
      }
      let parts = token.dropFirst(2)
        .split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      guard token.hasPrefix("--"),
        let option = command.options.first(where: { $0.name == parts.first.map(String.init) })
      else {
        throw UsageError("unknown option \(token)")
      }
      present.insert(option.name)
      if parts.count == 2 {
        values[option.name] = String(parts[1])
      } else if let placeholder = option.value {
        guard index < raw.count, !raw[index].hasPrefix("--") else {
          throw UsageError("option --\(option.name) needs a value: --\(option.name) <\(placeholder)>")
        }
        values[option.name] = raw[index]
        index += 1
      }
    }
  }

  func has(_ name: String) -> Bool { present.contains(name) }

  func string(_ name: String) -> String? { values[name] }

  func string(_ name: String, default fallback: String) -> String {
    values[name] ?? fallback
  }

  func requiredString(_ name: String) throws -> String {
    guard let value = values[name] else {
      throw UsageError("missing required option --\(name)")
    }
    return value
  }

  func int(_ name: String) throws -> Int? {
    guard let text = values[name] else { return nil }
    guard let value = Int(text) else {
      throw UsageError("--\(name) expects a whole number, got '\(text)'")
    }
    return value
  }

  func int(_ name: String, default fallback: Int) throws -> Int {
    try int(name) ?? fallback
  }

  func double(_ name: String, default fallback: Double) throws -> Double {
    guard let text = values[name] else { return fallback }
    guard let value = Double(text) else {
      throw UsageError("--\(name) expects a number, got '\(text)'")
    }
    return value
  }

  func url(_ name: String) -> URL? {
    values[name].map { URL(fileURLWithPath: $0) }
  }

  func requiredURL(_ name: String) throws -> URL {
    URL(fileURLWithPath: try requiredString(name))
  }
}
