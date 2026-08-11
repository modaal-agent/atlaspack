// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation
import Testing

@testable import AtlasPackCore

@Suite("Generated name enums")
struct NameEnumTests {
  @Test(
    "sprite names become camel-case cases",
    arguments: [
      ("big_board", "bigBoard"),
      ("card_big_1", "cardBig1"),
      ("ui/close-button", "uiCloseButton"),
      ("add.pictures.popup", "addPicturesPopup"),
      ("already", "already"),
      ("2x_icon", "_2xIcon"),
      ("with spaces", "withSpaces"),
    ])
  func caseNames(input: String, expected: String) {
    #expect(SwiftIdentifier.caseName(from: input) == expected)
  }

  /// A sprite called `default` would not compile as a bare case name.
  @Test("Swift keywords are escaped")
  func escapesKeywords() {
    #expect(SwiftIdentifier.caseName(from: "default") == "`default`")
    #expect(SwiftIdentifier.caseName(from: "class") == "`class`")
  }

  @Test("the enum names every sprite, sorted, with its raw value")
  func generatesEnum() throws {
    let source = try NameEnumGenerator().generate(
      atlasName: "Backgrounds",
      spriteNames: ["card_big_2", "big_board", "card_big_1"])

    #expect(source.contains("public enum BackgroundsSprite: String, CaseIterable, Sendable {"))
    #expect(source.contains(#"case bigBoard = "big_board""#))
    #expect(source.contains(#"case cardBig1 = "card_big_1""#))
    let board = source.range(of: "bigBoard")!
    let card = source.range(of: "cardBig1")!
    #expect(board.lowerBound < card.lowerBound)
    #expect(source.contains("Do not edit"))
  }

  @Test("the enum name is derived from the atlas name")
  func derivesTypeName() throws {
    let source = try NameEnumGenerator().generate(
      atlasName: "ipad_atlas_bg1-hd", spriteNames: ["a"])
    #expect(source.contains("enum IpadAtlasBg1HdSprite"))
  }

  /// Two sprites that differ only in punctuation would collapse into one case
  /// and silently drop a sprite from the enum.
  @Test("colliding case names are an error naming both sprites")
  func rejectsCollidingCaseNames() {
    do {
      _ = try NameEnumGenerator().generate(
        atlasName: "A", spriteNames: ["big_board", "big-board"])
      Issue.record("expected a contract error")
    } catch let error as ContractError {
      #expect(error.description.contains("big_board"))
      #expect(error.description.contains("big-board"))
    } catch {
      Issue.record("unexpected error \(error)")
    }
  }

  @Test("the access level is configurable")
  func honoursAccessLevel() throws {
    let source = try NameEnumGenerator(accessLevel: "internal").generate(
      atlasName: "A", spriteNames: ["a"])
    #expect(source.contains("internal enum ASprite"))
  }

  @Test("generation is stable across runs")
  func isDeterministic() throws {
    let generator = NameEnumGenerator()
    let names = ["z", "a", "m_1", "m_2"]
    #expect(
      try generator.generate(atlasName: "A", spriteNames: names)
        == generator.generate(atlasName: "A", spriteNames: names.reversed()))
  }
}

@Suite("On-disk layout")
struct AtlasLayoutTests {
  @Test(
    "map filenames split into atlas and page",
    arguments: [
      ("Backgrounds.1.json", "Backgrounds", 1),
      ("Backgrounds.12.json", "Backgrounds", 12),
      ("Backgrounds.json", "Backgrounds", 1),
      ("ipad_atlas_bg1-hd.2.json", "ipad_atlas_bg1-hd", 2),
    ])
  func parsesFilenames(filename: String, atlas: String, page: Int) {
    let parsed = AtlasLayout.parse(mapFilename: filename)
    #expect(parsed.atlas == atlas)
    #expect(parsed.page == page)
  }

  @Test("filenames follow the incumbent convention")
  func buildsFilenames() {
    #expect(AtlasLayout.mapFilename(atlas: "Backgrounds", page: 1) == "Backgrounds.1.json")
    #expect(AtlasLayout.pageFilename(atlas: "Backgrounds", page: 2) == "Backgrounds.2.pvr")
    #expect(AtlasLayout.namesFilename(atlas: "Backgrounds") == "BackgroundsSprite.swift")
  }
}
