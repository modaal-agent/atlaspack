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
    /// The file of a page with these pixels.
    public static func encode(_ image: RGBAImage, _ compression: PageCompression) throws -> Data {
      let pixels =
        compression.format == .astc4x4 ? try ASTC.encode(image) : Data(image.pixels)
      return try file(pixels: pixels, image.size, compression)
    }

    /// A page to convert: an image, or a page of the contract.
    public struct Source {
      private enum Content {
        case image(RGBAImage)
        case page(PageFile)
      }
      private let content: Content

      /// - Parameter isOfContract: Whether the page is one of this contract, whose
      ///   top row comes first. Another packer's `.pvr` has its rows in the order
      ///   that its metadata says.
      public init(contentsOf url: URL, isOfContract: Bool = true) throws {
        guard PageFile.isPage(url) else {
          content = .image(try RGBAImage.load(contentsOf: url))
          return
        }
        let page: PageFile
        do {
          page = try PageFile(contentsOf: url)
        } catch let error as ContractError {
          throw ContractError(url.lastPathComponent, error.description)
        }
        guard page.header.premultiplied, page.header.isSRGB else {
          throw ContractError(
            url.lastPathComponent,
            """
            is a PVR that is not premultiplied sRGB. Convert from the PNG the \
            packer produced instead, so premultiplication happens here.
            """)
        }
        content =
          !isOfContract && page.header.saysBottomRowFirst
          ? .image(try PageConverter.decode(page).upsideDown()) : .page(page)
      }

      public var size: PixelSize {
        switch content {
        case .image(let image): return image.size
        case .page(let page): return page.header.size
        }
      }

      /// The pixels, as a loader gets them.
      public func image() throws -> RGBAImage {
        switch content {
        case .image(let image): return image
        case .page(let page): return try PageConverter.decode(page)
        }
      }

      /// The file of the page. Blocks that are ASTC already stay as they are:
      /// made again, they would lose a little more.
      public func encoded(_ compression: PageCompression) throws -> Data {
        if case .page(let page) = content, page.header.format == compression.format {
          return try PageConverter.file(pixels: page.pixels(), size, compression)
        }
        return try PageConverter.encode(image(), compression)
      }
    }

    /// The pixels of a page's file, as a loader gets them.
    static func decode(_ page: PageFile) throws -> RGBAImage {
      let pixels = try page.pixels()
      switch page.header.format {
      case .rgba8888:
        return try RGBAImage(
          width: page.header.width, height: page.header.height, pixels: [UInt8](pixels))
      case .astc4x4:
        return try ASTC.decode(pixels, size: page.header.size)
      }
    }

    private static func file(
      pixels: Data, _ size: PixelSize, _ compression: PageCompression
    ) throws -> Data {
      let container = try PVR.encode(
        pixels: pixels, width: size.w, height: size.h, format: compression.format)
      return compression.isPacked ? try PageFile.pack(container) : container
    }
  }

  /// The `SpriteProbe` that can actually answer the pixel questions.
  public struct ImageIOSpriteProbe: SpriteProbe {
    public init() {}

    public var canInspectPixels: Bool { true }

    public func size(ofFileAt url: URL) throws -> PixelSize {
      if PageFile.isPage(url) { return try ImageHeader.size(ofFileAt: url) }
      // Headers first: the dimensions of an image take no decoding.
      if let size = try? ImageHeader.size(ofFileAt: url) { return size }
      return try RGBAImage.load(contentsOf: url).size
    }

    public func opaqueBounds(ofFileAt url: URL, alphaThreshold: UInt8) throws -> PixelRect? {
      try RGBAImage.load(contentsOf: url).opaqueBounds(alphaThreshold: alphaThreshold)
    }
  }

#endif
