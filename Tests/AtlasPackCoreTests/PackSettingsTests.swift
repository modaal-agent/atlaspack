// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation
import Testing

@testable import AtlasPackCore

@Suite("The settings beside the artwork")
struct PackSettingsTests {
  private func parse(_ text: String) throws -> PackSettings {
    try PackSettings(parsing: Data(text.utf8))
  }

  @Test("every option the file takes is read under its command-line name")
  func readsEveryOption() throws {
    let settings = try parse(
      """
      {
        "max-size": 2048, "max-pages": 3, "padding": 6, "extrude": 2, "border": 4,
        "rotate": true, "trim": false, "compression": "astc4x4"
      }
      """)
    #expect(settings.maxSize == 2048)
    #expect(settings.maxPages == 3)
    #expect(settings.padding == 6)
    #expect(settings.extrude == 2)
    #expect(settings.border == 4)
    #expect(settings.rotate == true)
    #expect(settings.trim == false)
    #expect(settings.compression == .astc4x4)
    #expect(try parse("{}") == PackSettings())
  }

  @Test("artwork without the file has no settings")
  func fileIsOptional() throws {
    let directory = try TemporaryDirectory()
    defer { directory.cleanUp() }
    try directory.write("one", to: "art/a.png")
    let art = directory.file("art")
    #expect(try PackSettings(ofSources: art) == PackSettings())

    try directory.write(#"{"trim": true}"#, to: "art/atlaspack.json")
    #expect(try PackSettings(ofSources: art).trim == true)
  }

  /// Read as "no settings", each of these would pack the atlas with the
  /// defaults and say nothing.
  @Test(
    "what the file cannot mean is an error that names the option",
    arguments: [
      (#"{"rotation": true}"#, "rotation"), (#"{"maxSize": 2048}"#, "maxSize"),
      (#"{"rotate": 1}"#, "rotate"), (#"{"padding": "4"}"#, "padding"),
      (#"{"padding": 1.5}"#, "padding"), (#"{"trim": null}"#, "trim"),
      (#"{"compression": "astc"}"#, "lzfse, astc4x4 or none"),
      (#"{"compression": true}"#, "compression"),
      ("[]", "object"), (#"{"rotate": true"#, "JSON"), ("", "JSON"),
    ])
  func refusals(text: String, mentions: String) throws {
    do {
      _ = try parse(text)
      Issue.record("expected a refusal of \(text)")
    } catch let error as ContractError {
      #expect(error.description.hasPrefix("atlaspack.json: "))
      #expect(error.description.contains(mentions))
    }
  }
}
