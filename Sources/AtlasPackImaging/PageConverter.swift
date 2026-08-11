// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import Foundation

  /// Page conversion — the main road for every producer that is not `pack`.
  ///
  /// Routing TexturePacker, free-tex-packer and Aseprite through here rather
  /// than asking each to write the final container collapses their setup to one
  /// setting (data format) and puts premultiplication, sRGB tagging and
  /// orientation metadata in one place that is tested.
  public enum PageConverter {
    /// PNG (or anything ImageIO reads) → premultiplied RGBA8888 PVR v3.
    public static func encodePVR(from imageURL: URL, to pvrURL: URL) throws -> PixelSize {
      let image = try RGBAImage.load(contentsOf: imageURL)
      let data = try PVR.encode(
        pixels: image.pixels,
        width: image.width,
        height: image.height,
        premultiplied: true,
        sRGB: true)
      try data.write(to: pvrURL, options: .atomic)
      return image.size
    }

    /// PVR → PNG, for looking at what actually got packed.
    public static func decodeToPNG(from pvrURL: URL, to pngURL: URL) throws -> PixelSize {
      let data = try Data(contentsOf: pvrURL)
      let (header, pixels) = try PVR.decodePixels(data)
      let image = try RGBAImage(width: header.width, height: header.height, pixels: pixels)
      try image.writePNG(to: pngURL)
      return image.size
    }
  }

  /// The `SpriteProbe` that can actually answer the pixel questions.
  public struct ImageIOSpriteProbe: SpriteProbe {
    public init() {}

    public var canInspectPixels: Bool { true }

    public func size(ofFileAt url: URL) throws -> PixelSize {
      // Headers first: reading dimensions out of a 28 MB page should not
      // decode it.
      if let size = try? ImageHeader.size(ofFileAt: url) { return size }
      return try RGBAImage.load(contentsOf: url).size
    }

    public func opaqueBounds(ofFileAt url: URL, alphaThreshold: UInt8) throws -> PixelRect? {
      try RGBAImage.load(contentsOf: url).opaqueBounds(alphaThreshold: alphaThreshold)
    }
  }

#endif
