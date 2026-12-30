// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import AtlasPackCore
import Foundation
import Testing

@testable import AtlasPackCLI

extension CommandLineTests {
  /// What `names` and `verify` make of the paths they are given.
  @Suite("Paths of atlases with several pages")
  struct PageMapTests {
    /// `Cards` has two pages and `Icons` one.
    private func makeAtlases(in directory: TemporaryDirectory) throws {
      try directory.writePage(1, of: "Cards", sprites: ["ace", "king"], to: "Atlases")
      try directory.writePage(2, of: "Cards", sprites: ["queen"], to: "Atlases")
      try directory.writePage(1, of: "Icons", sprites: ["close"], to: "Atlases")
    }

    @Test("the map of any page gives the enum of the whole atlas")
    func namesFromOnePage() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      try makeAtlases(in: directory)

      for page in ["Atlases/Cards.1.json", "Atlases/Cards.2.json"] {
        let out = directory.path("CardsSprite.swift")
        #expect(CommandLineTool.run(["names", directory.path(page), "--out", out, "--quiet"]) == 0)
        let source = try directory.text("CardsSprite.swift")
        #expect(source.contains("case ace") && source.contains("case queen"))
        #expect(!source.contains("case close"))
        #expect(
          CommandLineTool.run(
            ["names", directory.path(page), "--out", out, "--check", "--quiet"]) == 0)
      }
    }

    @Test("a directory for --out takes one enum per atlas, named after its type")
    func namesIntoADirectory() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      try makeAtlases(in: directory)
      try directory.writePage(1, of: "Level_2", sprites: ["door"], to: "Atlases")
      let atlases = directory.path("Atlases")

      // The slash makes the directory; without one an existing directory does.
      #expect(
        CommandLineTool.run(
          ["names", atlases, "--out", directory.path("Content") + "/", "--quiet"]) == 0)
      #expect(
        directory.files(in: "Content")
          == ["CardsSprite.swift", "IconsSprite.swift", "Level2Sprite.swift"])
      #expect(
        CommandLineTool.run(
          ["names", atlases, "--out", directory.path("Content"), "--check", "--quiet"]) == 0)

      // One file cannot hold the enums of three atlases.
      #expect(
        CommandLineTool.run(
          ["names", atlases, "--out", directory.path("All.swift"), "--quiet"]) == 2)
    }

    @Test("--check reports a sprite that is on no page")
    func staleNames() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      try makeAtlases(in: directory)
      let map = directory.path("Atlases/Cards.1.json")
      #expect(CommandLineTool.run(["names", map, "--quiet"]) == 0)
      #expect(CommandLineTool.run(["names", map, "--check", "--quiet"]) == 0)

      try directory.writePage(2, of: "Cards", sprites: ["jack"], to: "Atlases")
      #expect(CommandLineTool.run(["names", map, "--check", "--quiet"]) == 1)
    }

    @Test("verify checks every page of the atlas a map belongs to, and no other atlas")
    func verifyFromOnePage() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      try makeAtlases(in: directory)
      let map = directory.path("Atlases/Cards.1.json")
      #expect(CommandLineTool.run(["verify", map, "--quiet"]) == 0)

      try FileManager.default.removeItem(atPath: directory.path("Atlases/Icons.1.pvr"))
      #expect(CommandLineTool.run(["verify", map, "--quiet"]) == 0)
      #expect(CommandLineTool.run(["verify", directory.path("Atlases"), "--quiet"]) == 1)

      // A sprite of page 1 again on page 2.
      try directory.writePage(2, of: "Cards", sprites: ["ace"], to: "Atlases")
      #expect(CommandLineTool.run(["verify", map, "--quiet"]) == 1)
    }

    /// A shell pattern, `Atlases/Cards.*.json`, names every page.
    @Test("a map given twice is read once")
    func repeatedPaths() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      try makeAtlases(in: directory)
      let paths = ["Atlases/Cards.1.json", "Atlases/Cards.2.json", "Atlases"]
        .map { URL(fileURLWithPath: directory.path($0)) }

      let atlases = try AtlasLayout.load(paths: paths)
      #expect(atlases.map(\.name) == ["Cards", "Icons"])
      #expect(atlases[0].pages.map(\.index) == [1, 2])
    }

    @Test("the pages past the last one are found, and only this atlas's")
    func stalePages() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }
      for page in [1, 2, 3, 10] {
        try directory.writePage(page, of: "Cards", sprites: ["ace"], to: "Atlases")
      }
      try directory.writePage(3, of: "CardsBack", sprites: ["ace"], to: "Atlases")
      try directory.writePage(3, of: "Cards.4", sprites: ["ace"], to: "Atlases")

      let stale = try AtlasLayout.files(
        ofAtlas: "Cards", afterPage: 2, in: directory.url.appendingPathComponent("Atlases"))
      #expect(
        stale.map(\.lastPathComponent)
          == ["Cards.10.json", "Cards.10.pvr", "Cards.3.json", "Cards.3.pvr"])
    }
  }
}
