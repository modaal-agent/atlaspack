// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// The digest that ties a committed atlas back to the artwork it was packed
/// from — our SmartUpdate. `verify` recomputes it from `Art/<Atlas>/` and fails
/// on drift, which is what makes committing generated artifacts safe.
public enum SourceDigest {
  /// A manifest is hashed rather than the file bytes end to end. The manifest
  /// is stable, inspectable when someone needs to know *why* a digest moved,
  /// and — because each entry carries its own hash — extendable later to name
  /// the file that drifted without changing the outer digest's meaning.
  public static let manifestHeader = "atlaspack-source-digest-v1\n"

  public struct Source: Sendable, Equatable {
    /// Normalized sprite name (relative path, extension stripped).
    public var name: String
    public var url: URL

    public init(name: String, url: URL) {
      self.name = name
      self.url = url
    }
  }

  /// Enumerates sprite files under a directory, recursively.
  ///
  /// Names are relative paths with the extension stripped, so
  /// `Art/Backgrounds/ui/button.png` becomes `ui/button`. Hidden files and
  /// anything that is not a known image extension are skipped — `.DS_Store`
  /// must not be able to change an atlas's digest.
  public static func sources(in directory: URL) throws -> [Source] {
    let manager = FileManager.default
    guard
      let enumerator = manager.enumerator(
        at: directory,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles, .skipsPackageDescendants])
    else {
      throw ContractError(directory.path, "could not be read as a directory")
    }

    var found: [Source] = []
    for case let url as URL in enumerator {
      let values = try url.resourceValues(forKeys: [.isRegularFileKey])
      guard values.isRegularFile == true else { continue }
      guard SpriteName.imageExtensions.contains(url.pathExtension.lowercased()) else {
        continue
      }
      let relative = relativePath(of: url, under: directory)
      found.append(Source(name: SpriteName.normalize(relative), url: url))
    }

    let sorted = found.sorted { $0.name < $1.name }
    // Two files differing only by extension would collide into one sprite.
    for (previous, next) in zip(sorted, sorted.dropFirst()) where previous.name == next.name {
      throw ContractError(
        directory.path,
        """
        '\(previous.url.lastPathComponent)' and '\(next.url.lastPathComponent)' \
        both name the sprite '\(next.name)'.
        """)
    }
    return sorted
  }

  /// `sha256:<hex>` over the manifest of every source, in sorted-name order,
  /// and of the `PackSettings` file in `directory`, when it has one.
  public static func compute(for sources: [Source], in directory: URL) throws -> String {
    var hasher = SHA256()
    hasher.update(Data(manifestHeader.utf8))
    for source in sources.sorted(by: { $0.name < $1.name }) {
      let fileHash = try SHA256.hex(ofFileAt: source.url)
      hasher.update(Data("\(source.name) \(fileHash)\n".utf8))
    }
    if let settings = PackSettings.file(in: directory) {
      let fileHash = try SHA256.hex(ofFileAt: settings)
      hasher.update(Data("\(PackSettings.filename) \(fileHash)\n".utf8))
    }
    return "sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }

  public static func compute(forDirectory directory: URL) throws -> String {
    try compute(for: sources(in: directory), in: directory)
  }

  static func relativePath(of url: URL, under root: URL) -> String {
    let rootComponents = root.standardizedFileURL.pathComponents
    let urlComponents = url.standardizedFileURL.pathComponents
    guard urlComponents.count > rootComponents.count,
      Array(urlComponents.prefix(rootComponents.count)) == rootComponents
    else {
      return url.lastPathComponent
    }
    return urlComponents.dropFirst(rootComponents.count).joined(separator: "/")
  }
}
