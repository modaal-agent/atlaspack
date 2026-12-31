// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// On-disk naming: `<Name>.<n>.json` beside `<Name>.<n>.pvr.lzfse`, or
/// `<Name>.<n>.pvr` for a page that is not packed, `n` from 1.
public enum AtlasLayout {
  public static func mapFilename(atlas: String, page: Int) -> String {
    "\(atlas).\(page).json"
  }

  public static func pageFilename(
    atlas: String, page: Int, compression: PageCompression
  ) -> String {
    "\(atlas).\(page).\(compression.fileExtension)"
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
    return numbered(stem) ?? (stem, 1)
  }

  /// Splits the stem `Backgrounds.1`; nil for one that names no page.
  private static func numbered(_ stem: String) -> (atlas: String, page: Int)? {
    guard let dot = stem.lastIndex(of: "."),
      let index = Int(stem[stem.index(after: dot)...]), index >= 1
    else {
      return nil
    }
    return (String(stem[stem.startIndex..<dot]), index)
  }

  /// The page number in `<atlas>.<n>.<ext>`; nil for a file of another atlas
  /// or without a number.
  private static func page(of file: URL, atlas: String) -> Int? {
    guard let name = numbered(file.deletingPathExtension().lastPathComponent),
      name.atlas == atlas
    else { return nil }
    return name.page
  }

  /// The maps and pages of an atlas in a directory, each with its page number.
  public static func files(ofAtlas atlas: String, in directory: URL) throws
    -> [(page: Int, url: URL)]
  {
    try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
      .sorted { $0.path < $1.path }
      .compactMap { url in
        guard url.pathExtension.lowercased() == "json" || PageFile.isPage(url) else { return nil }
        // `Cards.1.pvr.lzfse` has two extensions.
        let isPacked = url.pathExtension.lowercased() == "lzfse"
        let file = isPacked ? url.deletingPathExtension() : url
        return page(of: file, atlas: atlas).map { (page: $0, url: url) }
      }
  }

  /// How to store the pages of an atlas in a directory when nobody says it.
  ///
  /// Packed, unless the directory has pages and none of them is: the loader of
  /// that project may be one that reads contract 1.0 only.
  public static func defaultCompression(in directory: URL) -> PageCompression {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    let isPlain = files.filter { $0.contains(".pvr") }.map { $0.hasSuffix(".pvr") }
    return !isPlain.isEmpty && isPlain.allSatisfy { $0 } ? .none : .lzfse
  }

  /// Loads every atlas reachable from the given paths. A path may be a map
  /// file or a directory of them; directories are scanned one level deep,
  /// which is how a `Resources/Atlases/` folder is laid out.
  ///
  /// The map of one page, `Backgrounds.1.json`, stands for its atlas: the maps
  /// of the other pages beside it are loaded with it. One page alone would
  /// check as an atlas that lacks the sprites of the others.
  public static func load(paths: [URL]) throws -> [AtlasDocument] {
    var mapURLs: [URL] = []
    let manager = FileManager.default

    for path in paths {
      var isDirectory: ObjCBool = false
      guard manager.fileExists(atPath: path.path, isDirectory: &isDirectory) else {
        throw ContractError(path.path, "no such file or directory")
      }
      if isDirectory.boolValue {
        mapURLs += try maps(in: path)
      } else {
        mapURLs.append(path)
        if let atlas = numbered(path.deletingPathExtension().lastPathComponent)?.atlas {
          mapURLs += try maps(in: path.deletingLastPathComponent())
            .filter { page(of: $0, atlas: atlas) != nil }
        }
      }
    }
    // Two paths can reach one map: a shell pattern names every page, and each
    // brings the others.
    var seen: Set<String> = []
    mapURLs = mapURLs.filter { seen.insert($0.resolvingSymlinksInPath().path).inserted }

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

  private static func maps(in directory: URL) throws -> [URL] {
    try FileManager.default
      .contentsOfDirectory(
        at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
      .filter { $0.pathExtension.lowercased() == "json" }
      // An atlas can be packed into the directory of its artwork.
      .filter { $0.lastPathComponent != PackSettings.filename }
  }
}
