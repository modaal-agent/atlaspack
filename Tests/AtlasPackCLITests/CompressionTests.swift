// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import Foundation
  import Testing

  @testable import AtlasPackCLI

  extension CommandLineTests {
    @Suite("How the pages of an atlas are stored")
    struct CompressionTests {
      private let directory: TemporaryDirectory

      init() throws {
        directory = try TemporaryDirectory()
        try directory.writeSprites(["ace", "king", "queen"], to: "Art/Cards")
      }

      private func pack(_ options: String..., to out: String = "Atlases") -> Int32 {
        CommandLineTool.run(
          ["pack", directory.path("Art/Cards"), "--out", directory.path(out), "--quiet"] + options)
      }

      private func convert(_ options: String...) -> Int32 {
        CommandLineTool.run(["convert", "--quiet"] + options)
      }

      private func url(_ name: String) -> URL { URL(fileURLWithPath: directory.path(name)) }

      private func settings(_ text: String) throws {
        try Data(text.utf8).write(to: url("Art/Cards/atlaspack.json"))
      }

      /// The page's file and what its map says of it: "Cards.1.pvr 1.0 RGBA8888".
      private func page(in out: String = "Atlases") throws -> String {
        let files = directory.files(in: out).filter { $0.contains(".pvr") }
        let meta = try AtlasMap.decode(Data(directory.text("\(out)/Cards.1.json").utf8)).meta
        #expect(files == [meta.image])
        return "\(meta.image) \(meta.version) \(meta.format)"
      }

      private let lzfse = "Cards.1.pvr.lzfse 1.1 RGBA8888"
      private let astc = "Cards.1.pvr.lzfse 1.1 ASTC_4x4"
      private let plain = "Cards.1.pvr 1.0 RGBA8888"

      @Test("the call wins over the settings, and they over what the directory has")
      func whichForm() throws {
        defer { directory.cleanUp() }
        #expect(pack() == 0)
        #expect(try page() == lzfse)
        #expect(pack("--compression", "none") == 0)
        #expect(try page() == plain)

        // The loader of this project may not know packed pages.
        #expect(pack() == 0)
        #expect(try page() == plain)

        try settings(#"{"compression": "astc4x4"}"#)
        #expect(pack() == 0)
        #expect(try page() == astc)
        #expect(pack("--compression", "none") == 0)
        #expect(try page() == plain)
        #expect(pack("--compression", "lzfse") == 0)
        #expect(try page() == lzfse)
      }

      @Test("verify takes an atlas in every form", arguments: PageCompression.allCases)
      func everyFormVerifies(compression: PageCompression) throws {
        defer { directory.cleanUp() }
        try settings(#"{"rotate": true, "trim": true}"#)
        #expect(pack("--compression", compression.rawValue) == 0)
        #expect(
          CommandLineTool.run([
            "verify", directory.path("Atlases"), "--sources", directory.path("Art/Cards"),
            "--quiet",
          ]) == 0)
      }

      /// Packed artwork is committed, so a second run must not change it.
      @Test("two runs write the same bytes", arguments: PageCompression.allCases)
      func isDeterministic(compression: PageCompression) throws {
        defer { directory.cleanUp() }
        #expect(pack("--compression", compression.rawValue) == 0)
        #expect(pack("--compression", compression.rawValue, to: "Again") == 0)
        #expect(directory.files(in: "Again") == directory.files(in: "Atlases"))
        for file in directory.files(in: "Again") {
          #expect(
            FileManager.default.contentsEqual(
              atPath: directory.path("Again/\(file)"), andPath: directory.path("Atlases/\(file)")))
        }
      }

      @Test("the name of the file says what convert makes of a page")
      func pageAlone() throws {
        defer { directory.cleanUp() }
        #expect(pack() == 0)
        let packed = directory.path("Atlases/Cards.1.pvr.lzfse")
        let plain = directory.path("page.pvr")
        let picture = directory.path("page.png")
        let again = directory.path("page.pvr.lzfse")

        #expect(convert("--page", packed, "--out", plain) == 0)
        #expect(convert("--page", plain, "--out", picture) == 0)
        #expect(convert("--page", picture, "--out", again) == 0)
        #expect(FileManager.default.contentsEqual(atPath: packed, andPath: again))
        #expect(try !PageFile(contentsOf: URL(fileURLWithPath: plain)).isPacked)

        #expect(convert("--page", picture, "--out", again, "--compression", "astc4x4") == 0)
        #expect(try PageFile(contentsOf: URL(fileURLWithPath: again)).header.format == .astc4x4)
        // Blocks go back to pixels where they are asked for.
        #expect(convert("--page", again, "--out", plain) == 0)
        #expect(try PageFile(contentsOf: URL(fileURLWithPath: plain)).header.format == .rgba8888)
      }

      @Test("convert stores an export as the settings or the call say")
      func wholeAtlas() throws {
        defer { directory.cleanUp() }
        #expect(pack() == 0)
        func convertAtlas(_ options: String...) -> Int32 {
          CommandLineTool.run(
            [
              "convert", "--map", directory.path("Atlases/Cards.1.json"), "--page",
              directory.path("Atlases/Cards.1.pvr.lzfse"), "--out", directory.path("Converted"),
              "--name", "Cards", "--sources", directory.path("Art/Cards"), "--quiet",
            ] + options)
        }
        #expect(convertAtlas() == 0)
        #expect(try page(in: "Converted") == lzfse)
        #expect(convertAtlas("--compression", "none") == 0)
        #expect(try page(in: "Converted") == plain)
        #expect(convertAtlas() == 0)
        #expect(try page(in: "Converted") == plain)
        try settings(#"{"compression": "astc4x4"}"#)
        #expect(convertAtlas() == 0)
        #expect(try page(in: "Converted") == astc)
      }

      /// TexturePacker can store the bottom row first. Its map counts from the top
      /// all the same, so with the rows taken as they come each sprite would be
      /// another part of the page, and nothing would say so.
      @Test("the rows of another packer's .pvr come in the order its metadata says")
      func bottomRowFirst() throws {
        defer { directory.cleanUp() }
        #expect(pack("--compression", "none") == 0)
        var map = try AtlasMap.decode(Data(directory.text("Atlases/Cards.1.json").utf8))
        let own = try Data(contentsOf: url("Atlases/Cards.1.pvr"))
        let start = own.count - map.meta.size.area * 4
        let row = map.meta.size.w * 4
        let rows = stride(from: start, to: own.count, by: row).map { own[$0..<$0 + row] }

        /// Converts a page with these rows and gives the pixels that come out.
        func converted(_ rows: some Sequence<Data>) throws -> Data {
          var page = own.prefix(start)
          page[start - 2] = 1  // The rows go up.
          for row in rows { page.append(row) }
          try FileManager.default.createDirectory(
            at: url("Export"), withIntermediateDirectories: true)
          try page.write(to: url("Export/Cards.1.pvr"))
          try map.encoded().write(to: url("Export/Cards.1.json"))
          #expect(
            convert(
              "--map", directory.path("Export/Cards.1.json"), "--page",
              directory.path("Export/Cards.1.pvr"), "--out", directory.path("Converted"),
              "--name", "Cards", "--compression", "none") == 0)
          return try PageFile(contentsOf: url("Converted/Cards.1.pvr")).pixels()
        }
        // Pages of 0.1 say the same as TexturePacker's and have the top row first.
        #expect(try converted(rows) == own.dropFirst(start))
        map.meta.modaal = nil
        #expect(try converted(rows.reversed()) == own.dropFirst(start))
      }

      @Test("a form the tool does not have, and a file that cannot hold it, are errors")
      func refusals() throws {
        defer { directory.cleanUp() }
        #expect(pack("--compression", "zip") == 2)
        #expect(pack("--compression", "none") == 0)
        let page = directory.path("Atlases/Cards.1.pvr")
        for (out, form) in [
          ("page.pvr", "lzfse"), ("page.pvr", "astc4x4"), ("page.pvr.lzfse", "none"),
          ("page.zip", "lzfse"),
        ] {
          #expect(
            convert("--page", page, "--out", directory.path(out), "--compression", form) == 2)
          #expect(!FileManager.default.fileExists(atPath: directory.path(out)))
        }
        #expect(convert("--page", page, "--out", directory.path("page.lzfse")) == 2)
      }
    }
  }

#endif
