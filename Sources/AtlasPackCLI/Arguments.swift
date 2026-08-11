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

  /// `booleanFlags` disambiguates `--flag --other` from `--option value`.
  init(_ raw: [String], booleanFlags: Set<String> = []) throws {
    var index = 0
    while index < raw.count {
      let token = raw[index]
      guard token.hasPrefix("--") else {
        positionals.append(token)
        index += 1
        continue
      }
      let body = String(token.dropFirst(2))
      if let equals = body.firstIndex(of: "=") {
        let name = String(body[body.startIndex..<equals])
        values[name] = String(body[body.index(after: equals)...])
        present.insert(name)
        index += 1
        continue
      }
      present.insert(body)
      if booleanFlags.contains(body) {
        index += 1
        continue
      }
      guard index + 1 < raw.count, !raw[index + 1].hasPrefix("--") else {
        throw UsageError("option --\(body) needs a value")
      }
      values[body] = raw[index + 1]
      index += 2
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

  func int(_ name: String, default fallback: Int) throws -> Int {
    guard let text = values[name] else { return fallback }
    guard let value = Int(text) else {
      throw UsageError("--\(name) expects a whole number, got '\(text)'")
    }
    return value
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

  /// Rejects options the command does not know, so a typo is not silence.
  func rejectUnknown(_ known: Set<String>) throws {
    let unknown = present.subtracting(known).sorted()
    guard unknown.isEmpty else {
      throw UsageError(
        "unknown option\(unknown.count > 1 ? "s" : "") "
          + unknown.map { "--\($0)" }.joined(separator: ", "))
    }
  }
}
