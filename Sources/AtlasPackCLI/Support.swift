// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import AtlasPackCore
import Foundation

/// Bumped by the release job's tag. Reported by `atlaspack version` and useful
/// when a bundled binary and a project's pinned dependency disagree.
let atlaspackVersion = "0.2.0"

enum Output {
  /// Set once while parsing arguments, before any work starts, and read from
  /// nowhere but the single thread that does that work. This tool spawns no
  /// concurrency at all.
  nonisolated(unsafe) static var quiet = false

  static func info(_ message: String) {
    guard !quiet else { return }
    print(message)
  }

  static func error(_ message: String) {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
  }

  /// Prints diagnostics worst-first and returns whether any were errors.
  @discardableResult
  static func report(_ diagnostics: [Diagnostic], header: String? = nil) -> Bool {
    let visible = diagnostics.filter { !quiet || $0.severity > .note }
    if !visible.isEmpty, let header {
      print(header)
    }
    for diagnostic in visible.sorted(by: { $0.severity > $1.severity }) {
      let line = "  " + diagnostic.formatted
      if diagnostic.severity == .error {
        FileHandle.standardError.write(Data((line + "\n").utf8))
      } else {
        print(line)
      }
    }
    return diagnostics.hasErrors
  }

  static func formatBytes(_ count: Int) -> String {
    let kibibytes = Double(count) / 1024
    return kibibytes < 1024
      ? String(format: "%.1f KiB", kibibytes) : String(format: "%.2f MiB", kibibytes / 1024)
  }
}

extension Arguments {
  /// The form that `--compression` names; nil without the option.
  func compression() throws -> PageCompression? {
    guard let name = string("compression") else { return nil }
    guard let compression = PageCompression(rawValue: name) else {
      throw UsageError("--compression takes \(PageCompression.names), got '\(name)'")
    }
    return compression
  }

  /// How to store an atlas's pages in `directory`: as the call says, or else as
  /// the settings beside its artwork say.
  func compression(_ settings: PackSettings?, in directory: URL) throws -> PageCompression {
    if let named = try compression() ?? settings?.compression { return named }
    let compression = AtlasLayout.defaultCompression(in: directory)
    if compression == .none {
      Output.info(
        """
        note: the pages in \(directory.lastPathComponent) are not packed, so these are not \
        either. --compression lzfse packs them, for a loader that reads contract \
        \(PageCompression.lzfse.contractVersion).
        """)
    }
    return compression
  }
}

enum PlatformSupport {
  /// `pack` and `convert` decode images, and the only decoder this tool has is
  /// ImageIO. The subcommands stay registered everywhere so the failure is a
  /// sentence rather than "unknown subcommand", and so `--help` is honest.
  static func requireImaging(_ subcommand: String) throws {
    #if !canImport(ImageIO)
      throw ContractError(
        "",
        """
        `atlaspack \(subcommand)` needs macOS — it decodes images through \
        ImageIO, which this platform does not have. Authoring artwork is a \
        desktop activity; `verify` and `names` run here so CI can still catch \
        drift.
        """)
    #endif
  }
}

extension FileManager {
  func ensureDirectory(at url: URL) throws {
    var isDirectory: ObjCBool = false
    if fileExists(atPath: url.path, isDirectory: &isDirectory) {
      guard isDirectory.boolValue else {
        throw ContractError(url.path, "exists and is not a directory")
      }
      return
    }
    try createDirectory(at: url, withIntermediateDirectories: true)
  }
}

/// Writes only when the bytes actually change.
///
/// Committed generated artifacts land in diffs and in file watchers; rewriting
/// an identical page on every pack would churn both for nothing.
@discardableResult
func writeIfChanged(_ data: Data, to url: URL) throws -> Bool {
  if let existing = try? Data(contentsOf: url), existing == data { return false }
  try data.write(to: url, options: .atomic)
  return true
}

/// Removes the files of an atlas's pages that are not in `written`: pages it no
/// longer has, and a page in another form. A loader counts the pages up from 1
/// and would load the former with the new ones.
func removeStalePages(
  ofAtlas atlas: String, page: Int? = nil, written: Set<String>, in directory: URL
) throws {
  for file in try AtlasLayout.files(ofAtlas: atlas, in: directory)
  where page == nil || file.page == page {
    let name = file.url.lastPathComponent
    guard !written.contains(name) else { continue }
    try FileManager.default.removeItem(at: file.url)
    Output.info("  removed \(name), which this atlas no longer has")
  }
}

/// Writes the enum that names an atlas's sprites into `directory`, in the file
/// named after its type.
func writeNames(_ source: String, atlas: String, to directory: URL) throws {
  try FileManager.default.ensureDirectory(at: directory)
  let file = AtlasLayout.namesFilename(atlas: atlas)
  try writeIfChanged(Data(source.utf8), to: directory.appendingPathComponent(file))
  Output.info("  \(file)")
}
