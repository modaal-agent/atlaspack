// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackImaging
  import Foundation
  import Testing

  @testable import AtlasPackCLI

  extension TemporaryDirectory {
    /// Writes opaque sprites of one size, each with a colour of its own.
    func writeSprites(_ names: [String], side: Int = 20, to directory: String) throws {
      let out = url.appendingPathComponent(directory)
      try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
      for (index, name) in names.enumerated() {
        var image = RGBAImage(width: side, height: side)
        for pixel in 0..<side * side {
          image.pixels[pixel * 4] = UInt8((index * 37) % 251)
          image.pixels[pixel * 4 + 1] = UInt8(pixel % 241)
          image.pixels[pixel * 4 + 3] = 255
        }
        try image.writePNG(to: out.appendingPathComponent("\(name).png"))
      }
    }
  }

  extension CommandLineTests {
    @Suite("Writing atlases")
    struct WritingTests {
      private let twelve = (0..<12).map { "sprite_\($0)" }

      /// Pages of 48 pixels, which hold four sprites of 20.
      private func pack(
        _ art: String, in directory: TemporaryDirectory, _ options: String...
      ) -> Int32 {
        CommandLineTool.run(
          [
            "pack", directory.path(art), "--out", directory.path("Atlases"),
            "--max-size", "48", "--quiet",
          ] + options)
      }

      @Test("pack writes a page and a map per page, and one enum")
      func writesEveryPage() throws {
        let directory = try TemporaryDirectory()
        defer { directory.cleanUp() }
        try directory.writeSprites(twelve, to: "Art/Cards")

        #expect(pack("Art/Cards", in: directory) == 0)
        #expect(
          directory.files(in: "Atlases") == [
            "Cards.1.json", "Cards.1.pvr", "Cards.2.json", "Cards.2.pvr", "Cards.3.json",
            "Cards.3.pvr", "CardsSprite.swift",
          ])
        let source = try directory.text("Atlases/CardsSprite.swift")
        for name in twelve { #expect(source.contains("\"\(name)\"")) }
      }

      /// A loader counts the pages up from 1, so it would load an old page 3
      /// with two new ones.
      @Test("pack removes the pages an atlas no longer has, and nothing else")
      func removesStalePages() throws {
        let directory = try TemporaryDirectory()
        defer { directory.cleanUp() }
        try directory.writeSprites(twelve, to: "Art/Cards")
        #expect(pack("Art/Cards", in: directory) == 0)
        try directory.writePage(2, of: "Icons", sprites: ["close"], to: "Atlases")
        try Data("notes".utf8).write(
          to: URL(fileURLWithPath: directory.path("Atlases/Cards.3.txt")))

        for name in twelve.dropFirst(3) {
          try FileManager.default.removeItem(atPath: directory.path("Art/Cards/\(name).png"))
        }
        #expect(pack("Art/Cards", in: directory) == 0)
        #expect(
          directory.files(in: "Atlases") == [
            "Cards.1.json", "Cards.1.pvr", "Cards.3.txt", "CardsSprite.swift",
            "Icons.2.json", "Icons.2.pvr",
          ])
      }

      @Test("an artwork error leaves the atlas as it was")
      func errorsWriteNothing() throws {
        let directory = try TemporaryDirectory()
        defer { directory.cleanUp() }
        try directory.writeSprites(twelve, to: "Art/Cards")
        #expect(pack("Art/Cards", in: directory) == 0)
        let before = try directory.files(in: "Atlases").map {
          try Data(contentsOf: URL(fileURLWithPath: directory.path("Atlases/\($0)")))
        }

        // More pages than allowed, then two names that give one case.
        try directory.writeSprites(["sprite_12"], to: "Art/Cards")
        #expect(pack("Art/Cards", in: directory, "--max-pages", "3") == 1)
        try directory.writeSprites(["sprite12"], to: "Art/Cards")
        #expect(pack("Art/Cards", in: directory) == 1)

        let after = try directory.files(in: "Atlases").map {
          try Data(contentsOf: URL(fileURLWithPath: directory.path("Atlases/\($0)")))
        }
        #expect(before == after)
      }

      @Test("--names-out takes the enum, --no-names writes none")
      func namesOut() throws {
        let directory = try TemporaryDirectory()
        defer { directory.cleanUp() }
        try directory.writeSprites(["door"], to: "Art/Level_2")

        #expect(pack("Art/Level_2", in: directory, "--no-names") == 0)
        #expect(directory.files(in: "Atlases") == ["Level_2.1.json", "Level_2.1.pvr"])
        #expect(
          pack("Art/Level_2", in: directory, "--names-out", directory.path("Content")) == 0)
        #expect(directory.files(in: "Atlases") == ["Level_2.1.json", "Level_2.1.pvr"])
        #expect(directory.files(in: "Content") == ["Level2Sprite.swift"])
      }

      @Test("with several atlases, --sources is the artwork of the one of its name")
      func sourcesOfOneAtlas() throws {
        let directory = try TemporaryDirectory()
        defer { directory.cleanUp() }
        try directory.writeSprites(["ace", "king"], to: "Art/Cards")
        try directory.writeSprites(["close"], to: "Art/Icons")
        #expect(pack("Art/Cards", in: directory) == 0)
        #expect(pack("Art/Icons", in: directory) == 0)
        func verify(_ sources: String) -> Int32 {
          CommandLineTool.run(
            [
              "verify", directory.path("Atlases"), "--sources", directory.path(sources),
              "--quiet",
            ])
        }

        #expect(verify("Art/Cards") == 0)
        #expect(verify("Art/Icons") == 0)
        #expect(verify("Art") == 2)

        try directory.writeSprites(["close"], side: 18, to: "Art/Icons")
        #expect(verify("Art/Icons") == 1)
        #expect(verify("Art/Cards") == 0)
      }

      /// One call per page is how a producer's multi-page export comes in.
      @Test("convert brings in an export of several pages, page by page")
      func convertsSeveralPages() throws {
        let directory = try TemporaryDirectory()
        defer { directory.cleanUp() }
        try directory.writeSprites(twelve, to: "Art/Cards")
        #expect(pack("Art/Cards", in: directory) == 0)
        let out = directory.path("Converted")

        for page in 1...3 {
          let png = directory.path("page_\(page).png")
          #expect(
            CommandLineTool.run([
              "convert", "--page", directory.path("Atlases/Cards.\(page).pvr"), "--out", png,
              "--quiet",
            ]) == 0)
          #expect(
            CommandLineTool.run([
              "convert", "--map", directory.path("Atlases/Cards.\(page).json"), "--page", png,
              "--out", out, "--name", "Cards", "--page-index", "\(page)",
              "--sources", directory.path("Art/Cards"), "--quiet",
            ]) == 0)
        }

        #expect(directory.files(in: "Converted") == directory.files(in: "Atlases"))
        #expect(
          try directory.text("Converted/CardsSprite.swift")
            == directory.text("Atlases/CardsSprite.swift"))
        #expect(
          CommandLineTool.run(
            ["verify", out, "--sources", directory.path("Art/Cards"), "--quiet"]) == 0)
      }

      @Test(
        "pack needs one sources directory and --out",
        arguments: [["pack"], ["pack", "Art"], ["pack", "Art", "Art2", "--out", "Atlases"]])
      func usageErrors(arguments: [String]) {
        #expect(CommandLineTool.run(arguments) == 2)
      }
    }
  }

#endif
