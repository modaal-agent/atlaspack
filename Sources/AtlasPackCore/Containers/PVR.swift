// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// PVR v3 container handling, restricted to the shape this pipeline uses: the
/// formats of `PixelFormat`, UnsignedByteNorm, 1 surface / 1 face / 1 mip.
///
/// Deliberately free of ImageIO and of every Apple framework — the header is 52
/// bytes of little-endian integers, so `verify` can check a page's dimensions
/// and its premultiplication flag on a Linux CI runner.
/// Anything outside the supported shape is rejected loudly rather than
/// silently mis-decoded.
public enum PVR {
  public static let headerLength = 52
  public static let magic: UInt32 = 0x0352_5650
  /// The magic number as the bytes a file starts with.
  static let magicBytes = Data([0x50, 0x56, 0x52, 0x03])
  public static let premultipliedFlag: UInt32 = 0x02
  public static let colourSpaceSRGB: UInt32 = 1

  public struct Header: Sendable, Equatable {
    public var flags: UInt32
    public var format: PixelFormat
    public var colourSpace: UInt32
    public var channelType: UInt32
    public var width: Int
    public var height: Int
    public var metaDataSize: Int
    /// Whether the orientation metadata says that the bottom row comes first. The
    /// pages of atlaspack 0.1 say so as well, and have the top row first.
    public var saysBottomRowFirst: Bool

    public var premultiplied: Bool { flags & PVR.premultipliedFlag != 0 }
    public var isSRGB: Bool { colourSpace == PVR.colourSpaceSRGB }
    public var pixelDataOffset: Int { PVR.headerLength + metaDataSize }
    public var pixelDataLength: Int { format.byteCount(size) }
    public var size: PixelSize { PixelSize(w: width, h: height) }
  }

  /// Texture-orientation metadata: fourCC `PVR\3`, key 3 (TextureOrientation),
  /// and a byte for each axis, 0 for right, down and in, 1 for left, up and out.
  ///
  /// Down says the first row in the file is the *top* row, which is what makes
  /// the map's top-left-origin coordinates describe these pixels. The loader
  /// reads raw pixels and never parses this, but a page that says otherwise would
  /// mislead every other tool that does.
  static let orientationMetadata: [UInt8] = [
    0x50, 0x56, 0x52, 0x03,  // fourCC 'PVR\3'
    0x03, 0x00, 0x00, 0x00,  // key 3 — TextureOrientation
    0x03, 0x00, 0x00, 0x00,  // 3 bytes of data
    0x00, 0x00, 0x00,  // x: right, y: down, z: in
  ]

  /// Reads the metadata of a page, which can hold other entries before this one.
  private static func saysBottomRowFirst(_ metadata: Data) -> Bool {
    var rest = metadata
    while let key = rest.number(at: 4), let size = rest.number(at: 8) {
      if rest.starts(with: magicBytes), key == 3 {
        return rest.number(at: 13, bytes: 1).map { $0 != 0 } ?? false
      }
      rest = rest.dropFirst(12 + size)
    }
    return false
  }

  // MARK: - Reading

  public static func readHeader(_ data: Data) throws -> Header {
    guard data.count >= headerLength else {
      throw ContractError("", "file is too small to hold a PVR v3 header")
    }
    func u32(_ offset: Int) -> UInt32 {
      data.withUnsafeBytes { raw in
        raw.loadUnaligned(fromByteOffset: raw.startIndex + offset, as: UInt32.self)
          .littleEndian
      }
    }

    guard u32(0) == magic else {
      throw ContractError("", "not a PVR v3 container")
    }
    let code = UInt64(u32(12)) << 32 | UInt64(u32(8))
    guard let format = PixelFormat.allCases.first(where: { $0.pvrCode == code }) else {
      throw ContractError(
        "",
        """
        unsupported pixel format 0x\(String(code, radix: 16)): a page holds \
        \(PixelFormat.allCases.map(\.rawValue).joined(separator: " or ")) pixels.
        """)
    }
    let channelType = u32(20)
    guard channelType == 0 else {
      throw ContractError("", "unsupported channel type \(channelType)")
    }
    let depth = u32(32)
    let surfaces = u32(36)
    let faces = u32(40)
    let mips = u32(44)
    guard depth == 1, surfaces == 1, faces == 1, mips == 1 else {
      throw ContractError(
        "",
        "unsupported surface layout depth=\(depth) surfaces=\(surfaces) "
          + "faces=\(faces) mips=\(mips)")
    }

    return Header(
      flags: u32(4),
      format: format,
      colourSpace: u32(16),
      channelType: channelType,
      // Height precedes width in PVR v3 — reversing them yields a plausible
      // page that is wrong in exactly the way nothing else catches.
      width: Int(u32(28)),
      height: Int(u32(24)),
      metaDataSize: Int(u32(48)),
      saysBottomRowFirst: saysBottomRowFirst(
        data.dropFirst(headerLength).prefix(Int(u32(48)))))
  }

  // MARK: - Writing

  public static func header(
    width: Int,
    height: Int,
    format: PixelFormat = .rgba8888,
    premultiplied: Bool,
    sRGB: Bool
  ) -> Data {
    var out = Data()
    func append(_ value: UInt32) {
      withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) }
    }
    append(magic)
    append(premultiplied ? premultipliedFlag : 0)
    append(UInt32(truncatingIfNeeded: format.pvrCode))
    append(UInt32(format.pvrCode >> 32))
    append(sRGB ? colourSpaceSRGB : 0)
    append(0)  // channel type: UnsignedByteNorm
    append(UInt32(height))
    append(UInt32(width))
    append(1)  // depth
    append(1)  // surfaces
    append(1)  // faces
    append(1)  // mip levels
    append(UInt32(orientationMetadata.count))
    out.append(contentsOf: orientationMetadata)
    return out
  }

  /// A complete page, not packed. Nothing volatile goes in, so two runs over the
  /// same pixels produce identical bytes.
  public static func encode(
    pixels: some DataProtocol,
    width: Int,
    height: Int,
    format: PixelFormat = .rgba8888,
    premultiplied: Bool = true,
    sRGB: Bool = true
  ) throws -> Data {
    let expected = format.byteCount(PixelSize(w: width, h: height))
    guard pixels.count == expected else {
      throw ContractError(
        "",
        "pixel buffer is \(pixels.count) bytes, expected \(expected) "
          + "for \(width)×\(height) \(format.rawValue)")
    }
    var out = header(
      width: width, height: height, format: format, premultiplied: premultiplied, sRGB: sRGB)
    out.append(contentsOf: pixels)
    return out
  }
}
