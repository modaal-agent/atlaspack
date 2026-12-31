// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// The options of `pack` that an atlas keeps beside its artwork, in a file
/// `atlaspack.json` under the names they have on the command line.
///
/// Whether sprites may be rotated depends on the code that draws them, so the
/// choice belongs to the atlas and not to the person who packs it. The file is
/// part of the source digest: `verify --sources` reports a change of it as it
/// reports a changed drawing.
public struct PackSettings: Equatable, Sendable {
  public static let filename = "atlaspack.json"
  /// The options the file takes, in the order the help lists them.
  public static let names = [
    "max-size", "max-pages", "padding", "extrude", "border", "rotate", "trim", "compression",
  ]

  public var maxSize: Int?
  public var maxPages: Int?
  public var padding: Int?
  public var extrude: Int?
  public var border: Int?
  public var rotate: Bool?
  public var trim: Bool?
  public var compression: PageCompression?

  public init() {}

  /// The settings of the artwork in `directory`: none when it has no file.
  public init(ofSources directory: URL) throws {
    if let file = Self.file(in: directory) {
      try self.init(parsing: Data(contentsOf: file))
    } else {
      self.init()
    }
  }

  static func file(in directory: URL) -> URL? {
    let file = directory.appendingPathComponent(filename)
    return FileManager.default.fileExists(atPath: file.path) ? file : nil
  }

  init(parsing data: Data) throws {
    let value: JSONValue
    do {
      value = try JSONValue.parse(data)
    } catch {
      throw ContractError(Self.filename, "is not valid JSON: \(error)")
    }
    guard let options = value.asObject else {
      throw ContractError(
        Self.filename, "must be an object of options, e.g. {\"rotate\": true}")
    }

    func read<Value>(
      _ name: String, _ kind: String, _ convert: (JSONValue) -> Value?
    ) throws -> Value? {
      guard let value = options[name] else { return nil }
      guard let converted = convert(value) else {
        throw ContractError(Self.filename, "'\(name)' must be \(kind)")
      }
      return converted
    }
    let number = "a whole number"
    maxSize = try read("max-size", number, \.asInt)
    maxPages = try read("max-pages", number, \.asInt)
    padding = try read("padding", number, \.asInt)
    extrude = try read("extrude", number, \.asInt)
    border = try read("border", number, \.asInt)
    rotate = try read("rotate", "true or false", \.asBool)
    trim = try read("trim", "true or false", \.asBool)
    compression = try read("compression", PageCompression.names) {
      $0.asString.flatMap(PageCompression.init(rawValue:))
    }

    // A misspelled option would otherwise be an atlas packed with the default.
    if let unknown = options.keys.filter({ !Self.names.contains($0) }).min() {
      throw ContractError(
        Self.filename,
        "has no option '\(unknown)'. It takes \(Self.names.joined(separator: ", ")).")
    }
  }
}
