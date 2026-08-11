// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// On-disk naming: `<Name>.<n>.json` beside `<Name>.<n>.pvr`, `n` from 1.
/// Keeps the incumbent pipeline's layout, so a migrated project's files sit
/// where they always sat.
public enum AtlasLayout {
  public static func mapFilename(atlas: String, page: Int) -> String {
    "\(atlas).\(page).json"
  }

  public static func pageFilename(atlas: String, page: Int, ext: String = "pvr") -> String {
    "\(atlas).\(page).\(ext)"
  }

  public static func namesFilename(atlas: String) -> String {
    "\(enumName(atlas: atlas)).swift"
  }

  public static func enumName(atlas: String) -> String {
    SwiftIdentifier.typeName(from: atlas) + "Sprite"
  }

  /// Splits `Backgrounds.1.json` into ("Backgrounds", 1). A map without the
  /// index infix is treated as page 1 of an atlas named after the file, so a
  /// one-page `Backgrounds.json` still works.
  public static func parse(mapFilename: String) -> (atlas: String, page: Int) {
    var stem = mapFilename
    if let dot = stem.lastIndex(of: "."), stem[stem.index(after: dot)...] == "json" {
      stem = String(stem[stem.startIndex..<dot])
    }
    guard let dot = stem.lastIndex(of: "."),
      let index = Int(stem[stem.index(after: dot)...]), index >= 1
    else {
      return (stem, 1)
    }
    return (String(stem[stem.startIndex..<dot]), index)
  }

  /// Loads every atlas reachable from the given paths. A path may be a map
  /// file or a directory of them; directories are scanned one level deep,
  /// which is how a `Resources/Atlases/` folder is laid out.
  public static func load(paths: [URL]) throws -> [AtlasDocument] {
    var mapURLs: [URL] = []
    let manager = FileManager.default

    for path in paths {
      var isDirectory: ObjCBool = false
      guard manager.fileExists(atPath: path.path, isDirectory: &isDirectory) else {
        throw ContractError(path.path, "no such file or directory")
      }
      if isDirectory.boolValue {
        let contents = try manager.contentsOfDirectory(
          at: path, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        mapURLs += contents.filter { $0.pathExtension.lowercased() == "json" }
      } else {
        mapURLs.append(path)
      }
    }

    guard !mapURLs.isEmpty else {
      throw ContractError("", "no .json maps found in the given paths")
    }

    var grouped: [String: [PageDocument]] = [:]
    for mapURL in mapURLs.sorted(by: { $0.path < $1.path }) {
      let data = try Data(contentsOf: mapURL)
      let map: AtlasMap
      do {
        map = try AtlasMap.decode(data)
      } catch let error as ContractError {
        throw ContractError(mapURL.lastPathComponent, error.description)
      }
      let (atlas, page) = parse(mapFilename: mapURL.lastPathComponent)
      let pageURL = mapURL.deletingLastPathComponent()
        .appendingPathComponent(map.meta.image)
      grouped[atlas, default: []].append(
        PageDocument(
          mapURL: mapURL,
          map: map,
          pageURL: manager.fileExists(atPath: pageURL.path) ? pageURL : nil,
          index: page))
    }

    return grouped
      .map { AtlasDocument(name: $0.key, pages: $0.value) }
      .sorted { $0.name < $1.name }
  }
}
