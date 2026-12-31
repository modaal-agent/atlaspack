// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import CoreGraphics
  import Foundation
  import ImageIO
  import Testing

  @testable import AtlasPackImaging

  /// Which end of the buffer is the top.
  ///
  /// Everything downstream — the map's top-left-origin coordinates, the PVR's
  /// `y: Down` orientation, the loader's y-flip — assumes row 0 is the top row.
  /// A flip here would not crash or warn; every sprite would simply be upside
  /// down, and the map would still validate perfectly. So it is pinned against
  /// a reference whose row order is defined rather than inferred.
  @Suite("Vertical orientation")
  struct OrientationTests {
    /// `CGImage(width:height:...provider:)` interprets its data top-row-first
    /// by definition, and PNG stores scanlines top-first. That gives a
    /// reference the decode path cannot be circular with: it is built by
    /// construction, not by drawing.
    private func referenceCGImage(top: (UInt8, UInt8, UInt8), bottom: (UInt8, UInt8, UInt8))
      throws -> CGImage
    {
      let width = 4
      let height = 2
      var bytes = [UInt8]()
      for _ in 0..<width {
        bytes.append(contentsOf: [top.0, top.1, top.2, 255])
      }
      for _ in 0..<width {
        bytes.append(contentsOf: [bottom.0, bottom.1, bottom.2, 255])
      }
      let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
      return try #require(
        CGImage(
          width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
          bytesPerRow: width * 4,
          space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
          provider: provider, decode: nil, shouldInterpolate: false,
          intent: .defaultIntent))
    }

    @Test("decoding keeps the top row at row 0")
    func decodePreservesRowOrder() throws {
      let red: (UInt8, UInt8, UInt8) = (255, 0, 0)
      let blue: (UInt8, UInt8, UInt8) = (0, 0, 255)
      let image = try RGBAImage(cgImage: referenceCGImage(top: red, bottom: blue))

      #expect(image.width == 4)
      #expect(image.height == 2)
      // Row 0 must be the red one. If this is blue, every sprite is upside down.
      #expect(image.pixels[image.byteOffset(x: 0, y: 0)] == 255)
      #expect(image.pixels[image.byteOffset(x: 0, y: 0) + 2] == 0)
      #expect(image.pixels[image.byteOffset(x: 0, y: 1)] == 0)
      #expect(image.pixels[image.byteOffset(x: 0, y: 1) + 2] == 255)
    }

    /// The contract stores a rotated sprite clockwise. Turned the other way it
    /// would still fit its rect, and be drawn upside down.
    @Test("a clockwise turn puts the top row on the right")
    func clockwiseTurn() {
      var image = RGBAImage(width: 3, height: 2)
      // 1 2 3
      // 4 5 6
      for (index, value) in [1, 2, 3, 4, 5, 6].enumerated() {
        for channel in 0..<4 { image.pixels[index * 4 + channel] = UInt8(value * 10 + channel) }
      }
      let turned = image.rotatedClockwise()
      #expect(turned.size == PixelSize(w: 2, h: 3))
      // 4 1
      // 5 2
      // 6 3
      let expected = [4, 1, 5, 2, 6, 3].flatMap { value in
        (0..<4).map { UInt8(value * 10 + $0) }
      }
      #expect(turned.pixels == expected)
    }

    @Test("a PNG round trip preserves row order")
    func pngRoundTripPreservesRowOrder() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }

      let original = try RGBAImage(
        cgImage: referenceCGImage(top: (255, 0, 0), bottom: (0, 0, 255)))
      let url = directory.file("probe.png")
      try original.writePNG(to: url)
      let reloaded = try RGBAImage.load(contentsOf: url)

      #expect(reloaded.meanChannelDifference(from: original) == 0)
    }

    @Test("a PVR round trip preserves row order and every byte")
    func pvrRoundTripIsLossless() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }

      let original = SpriteFactory.pattern(width: 13, height: 7, seed: 3)
      let pngURL = directory.file("in.png")
      try original.writePNG(to: pngURL)

      let pvrURL = directory.file("page.pvr")
      let size = try PageConverter.encodePVR(from: pngURL, to: pvrURL)
      #expect(size == PixelSize(w: 13, h: 7))

      let header = try PVR.readHeader(ofFileAt: pvrURL)
      #expect(header.premultiplied)
      #expect(header.isSRGB)

      let backURL = directory.file("out.png")
      _ = try PageConverter.decodeToPNG(from: pvrURL, to: backURL)
      let reloaded = try RGBAImage.load(contentsOf: backURL)
      #expect(reloaded.meanChannelDifference(from: original) == 0)
    }

    /// Straight alpha is what every packer exports by default, so this is the
    /// normal input to `convert` rather than an edge case.
    @Test("converting premultiplies a straight-alpha page")
    func convertPremultiplies() throws {
      let directory = try TemporaryDirectory()
      defer { directory.cleanUp() }

      // A half-transparent red pixel: straight (255,0,0,128) premultiplies to
      // (128,0,0,128).
      var straight = RGBAImage(width: 1, height: 1)
      straight.pixels = [255, 0, 0, 128]
      // Write it through CoreGraphics as a straight-alpha PNG.
      let provider = try #require(CGDataProvider(data: Data(straight.pixels) as CFData))
      let cgImage = try #require(
        CGImage(
          width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4,
          space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
          provider: provider, decode: nil, shouldInterpolate: false,
          intent: .defaultIntent))

      let pngURL = directory.file("straight.png")
      let destination = try #require(
        CGImageDestinationCreateWithURL(
          pngURL as CFURL, "public.png" as CFString, 1, nil))
      CGImageDestinationAddImage(destination, cgImage, nil)
      #expect(CGImageDestinationFinalize(destination))

      let loaded = try RGBAImage.load(contentsOf: pngURL)
      #expect(loaded.pixels[3] == 128)
      // Premultiplied: red is scaled by alpha rather than left at 255.
      #expect(loaded.pixels[0] < 200)
    }
  }

#endif
