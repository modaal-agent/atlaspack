// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AtlasPackCore
  import CoreGraphics
  import Foundation
  import ImageIO

  /// An 8-bit RGBA raster: row-major, **top row first**, premultiplied, sRGB.
  ///
  /// Top-row-first matches the map's top-left-origin coordinates, PNG's own
  /// scanline order, and the orientation that the contract's pages declare. So
  /// nothing in this pipeline is flipped but the `.pvr` of another packer that
  /// declares the opposite.
  public struct RGBAImage: Sendable {
    public let width: Int
    public let height: Int
    public var pixels: [UInt8]

    public init(width: Int, height: Int) {
      self.width = width
      self.height = height
      self.pixels = [UInt8](repeating: 0, count: max(0, width * height * 4))
    }

    public init(width: Int, height: Int, pixels: [UInt8]) throws {
      guard pixels.count == width * height * 4 else {
        throw ContractError(
          "", "pixel buffer is \(pixels.count) bytes, expected \(width * height * 4)")
      }
      self.width = width
      self.height = height
      self.pixels = pixels
    }

    public var size: PixelSize { PixelSize(w: width, h: height) }

    @inline(__always)
    public func byteOffset(x: Int, y: Int) -> Int { (y * width + x) * 4 }

    // MARK: - Decoding

    /// Decodes any format ImageIO reads into premultiplied sRGB.
    ///
    /// CoreGraphics does the premultiplication and the colour conversion, which
    /// is the whole reason `convert` exists: packers export straight alpha by
    /// default, and the runtime wants premultiplied pixels in an sRGB-tagged
    /// container.
    public static func load(contentsOf url: URL) throws -> RGBAImage {
      guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
        throw ContractError(url.lastPathComponent, "could not be opened as an image")
      }
      guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw ContractError(
          url.lastPathComponent,
          """
          could not be decoded. If it came out of a packer with a \
          content-protection key set, the file is encrypted.
          """)
      }
      return try RGBAImage(cgImage: image)
    }

    public init(cgImage: CGImage) throws {
      let width = cgImage.width
      let height = cgImage.height
      guard width > 0, height > 0 else {
        throw ContractError("", "image has a zero dimension")
      }
      var pixels = [UInt8](repeating: 0, count: width * height * 4)
      guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
        throw ContractError("", "could not create the sRGB color space")
      }
      let drew: Bool = pixels.withUnsafeMutableBytes { raw in
        guard
          let context = CGContext(
            data: raw.baseAddress,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        // 1:1, integral, no resampling — the pixels must survive untouched.
        context.interpolationQuality = .none
        context.draw(
          cgImage, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        return true
      }
      guard drew else { throw ContractError("", "could not create a bitmap context") }
      self.width = width
      self.height = height
      self.pixels = pixels
    }

    // MARK: - Encoding

    public func cgImage() throws -> CGImage {
      guard let provider = CGDataProvider(data: Data(pixels) as CFData) else {
        throw ContractError("", "could not wrap pixel data")
      }
      guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
        throw ContractError("", "could not create the sRGB color space")
      }
      guard
        let image = CGImage(
          width: width,
          height: height,
          bitsPerComponent: 8,
          bitsPerPixel: 32,
          bytesPerRow: width * 4,
          space: colorSpace,
          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
          provider: provider,
          decode: nil,
          shouldInterpolate: false,
          intent: .defaultIntent)
      else { throw ContractError("", "could not build a CGImage") }
      return image
    }

    /// Writes a PNG. ImageIO un-premultiplies on the way out, since PNG stores
    /// straight alpha — which is what makes this a faithful inspection format.
    public func writePNG(to url: URL) throws {
      let image = try cgImage()
      guard
        let destination = CGImageDestinationCreateWithURL(
          url as CFURL, "public.png" as CFString, 1, nil)
      else {
        throw ContractError(url.lastPathComponent, "could not create a PNG destination")
      }
      CGImageDestinationAddImage(destination, image, nil)
      guard CGImageDestinationFinalize(destination) else {
        throw ContractError(url.lastPathComponent, "PNG encoding failed")
      }
    }

    // MARK: - Blitting

    /// Copies `source` in at (x, y). Row-by-row, no interpolation, no blending
    /// — the destination pixels become the source pixels exactly.
    public mutating func blit(_ source: RGBAImage, x: Int, y: Int) {
      guard source.width > 0, source.height > 0 else { return }
      let rowBytes = source.width * 4
      source.pixels.withUnsafeBufferPointer { src in
        pixels.withUnsafeMutableBufferPointer { dst in
          for row in 0..<source.height {
            let destinationY = y + row
            guard destinationY >= 0, destinationY < height else { continue }
            let from = row * rowBytes
            let to = (destinationY * width + x) * 4
            guard to >= 0, to + rowBytes <= dst.count else { continue }
            (dst.baseAddress! + to).update(from: src.baseAddress! + from, count: rowBytes)
          }
        }
      }
    }

    /// Repeats the sprite's edge pixels outward into the gutter.
    ///
    /// Without it, a sprite sampled with linear filtering at a non-integral
    /// position or scale picks up whatever the packer left next door. The map's
    /// rect never covers these pixels — they exist only to be what the sampler
    /// finds when it reaches past the edge.
    public mutating func extrude(rect: PixelRect, by amount: Int) {
      guard amount > 0 else { return }
      for offset in 1...amount {
        // Left and right columns.
        for y in rect.y..<rect.maxY {
          copyPixel(fromX: rect.x, fromY: y, toX: rect.x - offset, toY: y)
          copyPixel(fromX: rect.maxX - 1, fromY: y, toX: rect.maxX - 1 + offset, toY: y)
        }
        // Top and bottom rows, including the corners already written above.
        for x in (rect.x - amount)..<(rect.maxX + amount) {
          copyPixel(fromX: x, fromY: rect.y, toX: x, toY: rect.y - offset)
          copyPixel(fromX: x, fromY: rect.maxY - 1, toX: x, toY: rect.maxY - 1 + offset)
        }
      }
    }

    @inline(__always)
    private mutating func copyPixel(fromX: Int, fromY: Int, toX: Int, toY: Int) {
      guard fromX >= 0, fromX < width, fromY >= 0, fromY < height,
        toX >= 0, toX < width, toY >= 0, toY < height
      else { return }
      let from = byteOffset(x: fromX, y: fromY)
      let to = byteOffset(x: toX, y: toY)
      pixels[to] = pixels[from]
      pixels[to + 1] = pixels[from + 1]
      pixels[to + 2] = pixels[from + 2]
      pixels[to + 3] = pixels[from + 3]
    }

    /// The image a quarter turn clockwise, which is how a rotated sprite lies
    /// on its page.
    public func rotatedClockwise() -> RGBAImage {
      var out = RGBAImage(width: height, height: width)
      pixels.withUnsafeBytes { from in
        out.pixels.withUnsafeMutableBytes { to in
          for y in 0..<height {
            for x in 0..<width {
              let pixel = from.load(fromByteOffset: byteOffset(x: x, y: y), as: UInt32.self)
              // The top row becomes the right column.
              to.storeBytes(
                of: pixel, toByteOffset: (x * height + height - 1 - y) * 4, as: UInt32.self)
            }
          }
        }
      }
      return out
    }

    /// The rows in the opposite order.
    func upsideDown() -> RGBAImage {
      var flipped = RGBAImage(width: width, height: height)
      let row = width * 4
      for y in 0..<height {
        let from = (height - 1 - y) * row
        flipped.pixels.replaceSubrange(y * row..<(y + 1) * row, with: pixels[from..<from + row])
      }
      return flipped
    }

    /// The sub-image at `rect`.
    public func cropped(to rect: PixelRect) throws -> RGBAImage {
      guard rect.x >= 0, rect.y >= 0, rect.maxX <= width, rect.maxY <= height else {
        throw ContractError("", "crop \(rect.description) is outside a \(size.description) image")
      }
      var out = RGBAImage(width: rect.w, height: rect.h)
      for row in 0..<rect.h {
        let from = byteOffset(x: rect.x, y: rect.y + row)
        let to = row * rect.w * 4
        out.pixels.replaceSubrange(
          to..<(to + rect.w * 4), with: pixels[from..<(from + rect.w * 4)])
      }
      return out
    }

    /// Bounding box of pixels with alpha at or above `threshold`.
    /// Empty (zero-sized at the origin) when the image is fully transparent.
    public func opaqueBounds(alphaThreshold: UInt8) -> PixelRect {
      var minX = width
      var minY = height
      var maxX = -1
      var maxY = -1
      for y in 0..<height {
        for x in 0..<width {
          let alpha = pixels[byteOffset(x: x, y: y) + 3]
          guard alpha >= alphaThreshold else { continue }
          if x < minX { minX = x }
          if x > maxX { maxX = x }
          if y < minY { minY = y }
          if y > maxY { maxY = y }
        }
      }
      guard maxX >= 0 else { return PixelRect(x: 0, y: 0, w: 0, h: 0) }
      return PixelRect(x: minX, y: minY, w: maxX - minX + 1, h: maxY - minY + 1)
    }
  }

#endif
