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

      @Test(
        "pack needs one sources directory and --out",
        arguments: [["pack"], ["pack", "Art"], ["pack", "Art", "Art2", "--out", "Atlases"]])
      func usageErrors(arguments: [String]) {
        #expect(CommandLineTool.run(arguments) == 2)
      }
    }
  }

#endif
