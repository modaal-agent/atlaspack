// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation
import Testing

@testable import AtlasPackCore

@Suite("Reading the contract")
struct MapDecodingTests {
  @Test("the documented example decodes, rotation and all")
  func decodesSpecExample() throws {
    let json = """
      {
        "frames": {
          "big_board": {
            "frame": { "x": 0, "y": 0, "w": 1130, "h": 1130 },
            "rotated": false,
            "trimmed": false,
            "spriteSourceSize": { "x": 0, "y": 0, "w": 1130, "h": 1130 },
            "sourceSize": { "w": 1130, "h": 1130 }
          },
          "cbg_big_r": {
            "frame": { "x": 1601, "y": 3537, "w": 44, "h": 380 },
            "rotated": true,
            "trimmed": false,
            "spriteSourceSize": { "x": 0, "y": 0, "w": 44, "h": 380 },
            "sourceSize": { "w": 44, "h": 380 }
          }
        },
        "meta": {
          "app": "atlaspack", "version": "1.0", "image": "Backgrounds.1.pvr",
          "format": "RGBA8888", "size": { "w": 3792, "h": 1858 }, "scale": "1",
          "modaal": {
            "atlas": "Backgrounds", "page": 1,
            "premultiplied": true, "colorSpace": "sRGB",
            "sourceDigest": "sha256:abc"
          }
        }
      }
      """
    let map = try AtlasMap.decode(Data(json.utf8))

    #expect(map.entries.count == 2)
    #expect(map.names == ["big_board", "cbg_big_r"])
    #expect(map["cbg_big_r"]?.rotated == true)
    #expect(map["cbg_big_r"]?.sheetRect == PixelRect(x: 1601, y: 3537, w: 380, h: 44))
    #expect(map.meta.modaal?.sourceDigest == "sha256:abc")
    #expect(map.meta.size == PixelSize(w: 3792, h: 1858))
  }

  /// `trimSpriteNames` is off by default in TexturePacker, so the default
  /// export carries extensions. Rejecting that would fail the recommended path
  /// on its own unmodified output.
  @Test("producer names keep their extension and normalize on ingest")
  func normalizesProducerNames() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("big_board.png", x: 0, y: 0, w: 10, h: 10)],
      pageWidth: 64, pageHeight: 64)
    let map = try AtlasMap.decode(Data(json.utf8))
    #expect(map.names == ["big_board"])
    #expect(map.entries[0].producerName == "big_board.png")
  }

  @Test("two names normalizing to one are an error that names both")
  func collidingNamesAreRejected() {
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite("hero.png", x: 0, y: 0, w: 10, h: 10),
        MapFixture.Sprite("hero", x: 16, y: 0, w: 10, h: 10),
      ],
      pageWidth: 64, pageHeight: 64)

    #expect(throws: ContractError.self) {
      try AtlasMap.decode(Data(json.utf8))
    }
    let error = (try? AtlasMap.decode(Data(json.utf8))).map { _ in "" }
    #expect(error == nil)
  }

  /// TexturePacker stamps `meta.smartupdate`; other producers stamp their own.
  @Test("unknown meta and frame keys are ignored")
  func ignoresUnknownKeys() throws {
    let json = """
      {
        "frames": {
          "a": {
            "frame": {"x":0,"y":0,"w":8,"h":8},
            "rotated": false, "trimmed": false,
            "spriteSourceSize": {"x":0,"y":0,"w":8,"h":8},
            "sourceSize": {"w":8,"h":8},
            "someProducerExtra": {"nested": [1, 2, 3]}
          }
        },
        "meta": {
          "image": "T.1.pvr", "size": {"w":16,"h":16},
          "smartupdate": "$TexturePacker:SmartUpdate:abc$",
          "somethingElse": 42
        }
      }
      """
    let map = try AtlasMap.decode(Data(json.utf8))
    #expect(map.entries.count == 1)
  }

  /// `meta.modaal` is our namespace, so a typo in it is a mistake rather than
  /// somebody else's extension.
  @Test("an unknown meta.modaal key is an error")
  func rejectsUnknownModaalKey() {
    let json = """
      {
        "frames": {},
        "meta": {
          "image": "T.1.pvr", "size": {"w":16,"h":16},
          "modaal": {
            "atlas": "T", "page": 1, "premultiplied": true,
            "colorSpace": "sRGB", "premultipled": true
          }
        }
      }
      """
    #expect(throws: ContractError.self) { try AtlasMap.decode(Data(json.utf8)) }
  }

  /// The reason this parser does not go through JSONSerialization: NSNumber
  /// bridges `1` to `true`, and `rotated` sits right next to integer geometry.
  @Test("a numeric `rotated` is rejected rather than coerced")
  func rejectsNumericBoolean() {
    let json = """
      {
        "frames": {
          "a": { "frame": {"x":0,"y":0,"w":8,"h":8}, "rotated": 1 }
        },
        "meta": { "image": "T.1.pvr", "size": {"w":16,"h":16} }
      }
      """
    #expect(throws: ContractError.self) { try AtlasMap.decode(Data(json.utf8)) }
  }

  @Test("a fractional pixel coordinate is rejected")
  func rejectsFractionalCoordinate() {
    let json = """
      {
        "frames": {
          "a": { "frame": {"x":0.5,"y":0,"w":8,"h":8} }
        },
        "meta": { "image": "T.1.pvr", "size": {"w":16,"h":16} }
      }
      """
    #expect(throws: ContractError.self) { try AtlasMap.decode(Data(json.utf8)) }
  }

  /// A one-setting mistake with a baffling failure, so it gets its own message.
  @Test("a JSON (array) export is diagnosed by name")
  func diagnosesArrayFormat() {
    let json = """
      {
        "frames": [ { "filename": "a.png", "frame": {"x":0,"y":0,"w":8,"h":8} } ],
        "meta": { "image": "T.1.png", "size": {"w":16,"h":16} }
      }
      """
    do {
      _ = try AtlasMap.decode(Data(json.utf8))
      Issue.record("expected a contract error")
    } catch let error as ContractError {
      #expect(error.description.contains("JSON (hash)"))
    } catch {
      Issue.record("unexpected error \(error)")
    }
  }

  @Test("a pivot is decoded, never dropped")
  func decodesPivot() throws {
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8, pivot: (x: 0, y: 0))
      ],
      pageWidth: 16, pageHeight: 16)
    let map = try AtlasMap.decode(Data(json.utf8))
    #expect(map["a"]?.pivot == Pivot(x: 0, y: 0))
  }

  @Test("a map atlaspack wrote at a contract version this build does not know is refused")
  func refusesForeignContractVersion() throws {
    func decode(version: String) throws -> AtlasMap {
      let json = MapFixture.json(
        sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
        pageWidth: 16, pageHeight: 16, app: "atlaspack", version: version)
      return try AtlasMap.decode(Data(json.utf8))
    }
    for compression in PageCompression.allCases {
      #expect(
        try decode(version: compression.contractVersion).meta.version
          == compression.contractVersion)
    }
    #expect(throws: ContractError.self) { try decode(version: "1.2") }
    #expect(throws: ContractError.self) { try decode(version: "2.0") }
  }

  /// TexturePacker also writes `"version": "1.0"`, but a producer's version
  /// describes its own format revision and is not ours to police.
  @Test("another producer's meta.version is left alone")
  func allowsForeignProducerVersion() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
      pageWidth: 16, pageHeight: 16, app: "TexturePacker", version: "7.6.3")
    let map = try AtlasMap.decode(Data(json.utf8))
    #expect(map.meta.app == "TexturePacker")
  }
}

@Suite("Writing the contract")
struct MapEncodingTests {
  @Test("encoding is stable across runs and round-trips")
  func roundTrips() throws {
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite("zebra", x: 20, y: 0, w: 8, h: 8),
        MapFixture.Sprite(
          "alpha", x: 0, y: 0, w: 44, h: 380, rotated: true),
        MapFixture.Sprite(
          "middle", x: 0, y: 40, w: 6, h: 6, trimmed: true,
          sourceSize: (w: 10, h: 10), spriteSourceSize: (x: 2, y: 3, w: 6, h: 6)),
      ],
      pageWidth: 512, pageHeight: 512, digest: "sha256:deadbeef")

    let map = try AtlasMap.decode(Data(json.utf8))
    let encoded = map.encoded()
    let again = try AtlasMap.decode(encoded)

    #expect(map.encoded() == encoded)  // same input, same bytes
    #expect(again.encoded() == encoded)  // and stable through a round trip
    #expect(again.names == ["alpha", "middle", "zebra"])
    #expect(again["alpha"]?.rotated == true)
    #expect(again["middle"]?.spriteSourceSize == PixelRect(x: 2, y: 3, w: 6, h: 6))
    #expect(again.meta.modaal?.sourceDigest == "sha256:deadbeef")
  }

  @Test("frames are written in sorted-name order regardless of input order")
  func sortsFrames() throws {
    let json = MapFixture.json(
      sprites: [
        MapFixture.Sprite("c", x: 0, y: 0, w: 4, h: 4),
        MapFixture.Sprite("a", x: 8, y: 0, w: 4, h: 4),
        MapFixture.Sprite("b", x: 16, y: 0, w: 4, h: 4),
      ],
      pageWidth: 64, pageHeight: 64)
    let text = String(decoding: try AtlasMap.decode(Data(json.utf8)).encoded(), as: UTF8.self)
    let a = text.range(of: "\"a\"")!
    let b = text.range(of: "\"b\"")!
    let c = text.range(of: "\"c\"")!
    #expect(a.lowerBound < b.lowerBound)
    #expect(b.lowerBound < c.lowerBound)
  }

  @Test("no pivot is written when the producer wrote none")
  func omitsAbsentPivot() throws {
    let json = MapFixture.json(
      sprites: [MapFixture.Sprite("a", x: 0, y: 0, w: 8, h: 8)],
      pageWidth: 16, pageHeight: 16)
    let text = String(decoding: try AtlasMap.decode(Data(json.utf8)).encoded(), as: UTF8.self)
    #expect(!text.contains("pivot"))
  }
}
