// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

public struct ContractError: Error, CustomStringConvertible {
  public var path: String
  public var message: String

  public init(_ path: String, _ message: String) {
    self.path = path
    self.message = message
  }

  public var description: String {
    path.isEmpty ? message : "\(path): \(message)"
  }
}

// MARK: - Reading

extension AtlasMap {
  public static func decode(_ data: Data) throws -> AtlasMap {
    let root: JSONValue
    do {
      root = try JSONValue.parse(data)
    } catch let error as JSONParseError {
      throw ContractError("", "not valid JSON — \(error)")
    }
    guard let object = root.asObject else {
      throw ContractError("", "expected a JSON object at the top level")
    }
    guard let framesValue = object["frames"] else {
      throw ContractError("frames", "missing")
    }
    // TexturePacker's "JSON (array)" exporter writes an array here. It is a
    // one-setting mistake with a confusing failure, so it gets its own message
    // rather than a generic type error.
    if case .array = framesValue {
      throw ContractError(
        "frames",
        """
        this is a JSON (array) export; the contract needs JSON (hash). \
        In TexturePacker set Data format to "JSON (hash)" and re-export.
        """)
    }
    guard let frames = framesValue.asObject else {
      throw ContractError("frames", "expected an object, found \(framesValue.typeName)")
    }

    var entries: [AtlasMap.Entry] = []
    var seen: [String: String] = [:]  // normalized -> producer name
    for producerName in frames.keys.sorted() {
      let normalized = SpriteName.normalize(producerName)
      if let previous = seen[normalized] {
        throw ContractError(
          "frames",
          """
          '\(previous)' and '\(producerName)' both normalize to '\(normalized)'. \
          Sprite names must be unique once a trailing image extension is stripped.
          """)
      }
      seen[normalized] = producerName
      let frame = try decodeFrame(frames[producerName]!, at: "frames.\(producerName)")
      entries.append(
        AtlasMap.Entry(name: normalized, producerName: producerName, frame: frame))
    }

    guard let metaValue = object["meta"], let metaObject = metaValue.asObject else {
      throw ContractError("meta", "missing or not an object")
    }
    let meta = try decodeMeta(metaObject)
    return AtlasMap(entries: entries, meta: meta)
  }

  private static func decodeFrame(_ value: JSONValue, at path: String) throws -> Frame {
    guard let object = value.asObject else {
      throw ContractError(path, "expected an object, found \(value.typeName)")
    }
    guard let frameValue = object["frame"] else {
      throw ContractError("\(path).frame", "missing")
    }
    let frame = try decodeRect(frameValue, at: "\(path).frame")

    let rotated = try decodeOptionalBool(object["rotated"], at: "\(path).rotated") ?? false
    let trimmed = try decodeOptionalBool(object["trimmed"], at: "\(path).trimmed") ?? false

    let spriteSourceSize: PixelRect
    if let value = object["spriteSourceSize"] {
      spriteSourceSize = try decodeRect(value, at: "\(path).spriteSourceSize")
    } else {
      spriteSourceSize = PixelRect(x: 0, y: 0, w: frame.w, h: frame.h)
    }

    let sourceSize: PixelSize
    if let value = object["sourceSize"] {
      sourceSize = try decodeSize(value, at: "\(path).sourceSize")
    } else {
      sourceSize = PixelSize(w: frame.w, h: frame.h)
    }

    // Every other unrecognized frame key is ignored by design; `pivot` is the
    // one exception, because ignoring it silently misplaces the sprite.
    var pivot: Pivot?
    if let value = object["pivot"] {
      guard let point = value.asObject,
        let x = point["x"]?.asDouble, let y = point["y"]?.asDouble
      else {
        throw ContractError("\(path).pivot", "expected an object with numeric x and y")
      }
      pivot = Pivot(x: x, y: y)
    }

    return Frame(
      frame: frame,
      rotated: rotated,
      trimmed: trimmed,
      spriteSourceSize: spriteSourceSize,
      sourceSize: sourceSize,
      pivot: pivot)
  }

  private static func decodeMeta(_ object: [String: JSONValue]) throws -> Meta {
    guard let sizeValue = object["size"] else {
      throw ContractError("meta.size", "missing")
    }
    let size = try decodeSize(sizeValue, at: "meta.size")

    guard let image = object["image"]?.asString, !image.isEmpty else {
      throw ContractError("meta.image", "missing or not a non-empty string")
    }

    let app = object["app"]?.asString ?? ""
    let version = object["version"]?.asScalarString ?? ""
    let format = object["format"]?.asString ?? "RGBA8888"
    let scale = object["scale"]?.asScalarString ?? "1"

    // Only enforce the contract version on maps we wrote. A foreign producer's
    // `meta.version` describes its own format revision and is not ours to
    // police — TexturePacker happens to write "1.0" here too.
    if app == ContractVersion.writerName, !ContractVersion.known.contains(version) {
      throw ContractError(
        "meta.version",
        """
        map was written by atlaspack at contract version '\(version)', \
        but this build speaks \(ContractVersion.known.joined(separator: " and ")).
        """)
    }

    var modaal: ModaalMeta?
    if let modaalValue = object["modaal"] {
      guard let modaalObject = modaalValue.asObject else {
        throw ContractError("meta.modaal", "expected an object")
      }
      // Ours, so a typo here is a mistake rather than someone's extension.
      for key in modaalObject.keys.sorted() where !ModaalMeta.knownKeys.contains(key) {
        throw ContractError(
          "meta.modaal.\(key)",
          """
          unknown key. meta.modaal is atlaspack's own namespace; \
          known keys are \(ModaalMeta.knownKeys.sorted().joined(separator: ", ")).
          """)
      }
      guard let premultiplied = modaalObject["premultiplied"]?.asBool else {
        throw ContractError("meta.modaal.premultiplied", "missing or not a boolean")
      }
      guard let colorSpace = modaalObject["colorSpace"]?.asString else {
        throw ContractError("meta.modaal.colorSpace", "missing or not a string")
      }
      var sourceDigest: String?
      if let value = modaalObject["sourceDigest"] {
        guard let text = value.asString else {
          throw ContractError("meta.modaal.sourceDigest", "not a string")
        }
        sourceDigest = text
      }
      guard let atlas = modaalObject["atlas"]?.asString else {
        throw ContractError("meta.modaal.atlas", "missing or not a string")
      }
      guard let page = modaalObject["page"]?.asInt, page >= 1 else {
        throw ContractError("meta.modaal.page", "missing, or not an integer >= 1")
      }
      modaal = ModaalMeta(
        premultiplied: premultiplied,
        colorSpace: colorSpace,
        sourceDigest: sourceDigest,
        page: page,
        atlas: atlas)
    }

    return Meta(
      app: app,
      version: version,
      image: image,
      format: format,
      size: size,
      scale: scale,
      modaal: modaal)
  }

  private static func decodeRect(_ value: JSONValue, at path: String) throws -> PixelRect {
    guard let object = value.asObject else {
      throw ContractError(path, "expected an object, found \(value.typeName)")
    }
    return PixelRect(
      x: try requireInt(object["x"], at: "\(path).x"),
      y: try requireInt(object["y"], at: "\(path).y"),
      w: try requireInt(object["w"], at: "\(path).w"),
      h: try requireInt(object["h"], at: "\(path).h"))
  }

  private static func decodeSize(_ value: JSONValue, at path: String) throws -> PixelSize {
    guard let object = value.asObject else {
      throw ContractError(path, "expected an object, found \(value.typeName)")
    }
    return PixelSize(
      w: try requireInt(object["w"], at: "\(path).w"),
      h: try requireInt(object["h"], at: "\(path).h"))
  }

  private static func requireInt(_ value: JSONValue?, at path: String) throws -> Int {
    guard let value else { throw ContractError(path, "missing") }
    guard let int = value.asInt else {
      throw ContractError(
        path, "expected a whole number of pixels, found \(value.typeName)")
    }
    return int
  }

  private static func decodeOptionalBool(_ value: JSONValue?, at path: String) throws
    -> Bool?
  {
    guard let value else { return nil }
    guard let bool = value.asBool else {
      throw ContractError(path, "expected true or false, found \(value.typeName)")
    }
    return bool
  }
}

// MARK: - Writing

extension AtlasMap {
  /// Deterministic by construction: frames in sorted-name order, fixed key
  /// order, no timestamps, no host paths. Two runs over the same sources must
  /// produce byte-identical output, which is what makes committing the
  /// artifacts safe.
  public func encoded() -> Data {
    let text = JSONWriter.object { writer in
      writer.writeObject("frames") { frames in
        for entry in entries {
          frames.writeObject(entry.name) { frame in
            let rect = entry.frame.frame
            frame.writeRect("frame", x: rect.x, y: rect.y, w: rect.w, h: rect.h)
            frame.write("rotated", entry.frame.rotated)
            frame.write("trimmed", entry.frame.trimmed)
            let sss = entry.frame.spriteSourceSize
            frame.writeRect(
              "spriteSourceSize", x: sss.x, y: sss.y, w: sss.w, h: sss.h)
            frame.writeSize(
              "sourceSize", w: entry.frame.sourceSize.w, h: entry.frame.sourceSize.h)
            if let pivot = entry.frame.pivot {
              frame.writePoint("pivot", x: pivot.x, y: pivot.y)
            }
          }
        }
      }
      writer.writeObject("meta") { meta in
        meta.write("app", self.meta.app)
        meta.write("version", self.meta.version)
        meta.write("image", self.meta.image)
        meta.write("format", self.meta.format)
        meta.writeSize("size", w: self.meta.size.w, h: self.meta.size.h)
        meta.write("scale", self.meta.scale)
        if let modaal = self.meta.modaal {
          meta.writeObject("modaal") { block in
            block.write("atlas", modaal.atlas)
            block.write("page", modaal.page)
            block.write("premultiplied", modaal.premultiplied)
            block.write("colorSpace", modaal.colorSpace)
            if let digest = modaal.sourceDigest {
              block.write("sourceDigest", digest)
            }
          }
        }
      }
    }
    return Data(text.utf8)
  }
}
