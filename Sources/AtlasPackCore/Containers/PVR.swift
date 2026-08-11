// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// PVR v3 container handling, restricted to the one shape this pipeline uses:
/// uncompressed RGBA8888, UnsignedByteNorm, 1 surface / 1 face / 1 mip.
///
/// Deliberately free of ImageIO and of every Apple framework — the header is 52
/// bytes of little-endian integers, so `verify` can check a page's dimensions
/// and its premultiplication flag on a Linux CI runner.
/// Anything outside the supported shape is rejected loudly rather than
/// silently mis-decoded.
public enum PVR {
  public static let headerLength = 52
  public static let magic: UInt32 = 0x0352_5650
  /// "rgba" in the low word, 8/8/8/8 in the high word.
  public static let rgba8888Lo: UInt32 = 0x6162_6772
  public static let rgba8888Hi: UInt32 = 0x0808_0808
  public static let premultipliedFlag: UInt32 = 0x02
  public static let colourSpaceSRGB: UInt32 = 1

  public struct Header: Sendable, Equatable {
    public var flags: UInt32
    public var colourSpace: UInt32
    public var channelType: UInt32
    public var width: Int
    public var height: Int
    public var metaDataSize: Int

    public var premultiplied: Bool { flags & PVR.premultipliedFlag != 0 }
    public var isSRGB: Bool { colourSpace == PVR.colourSpaceSRGB }
    public var pixelDataOffset: Int { PVR.headerLength + metaDataSize }
    public var pixelDataLength: Int { width * height * 4 }
    public var size: PixelSize { PixelSize(w: width, h: height) }
  }

  /// Texture-orientation metadata, matching the pages the incumbent pipeline
  /// ships byte-for-byte: fourCC `PVR\3`, key 3 (TextureOrientation), 3 bytes
  /// of axis data `[x: 0 Right, y: 1 Down, z: 0 Out]`.
  ///
  /// `y: Down` says the first row in the file is the *top* row, which is what
  /// makes the map's top-left-origin coordinates describe these pixels. The
  /// loader reads raw pixels and never parses this, but a page that says
  /// otherwise would mislead every other tool that does.
  static let orientationMetadata: [UInt8] = [
    0x50, 0x56, 0x52, 0x03,  // fourCC 'PVR\3'
    0x03, 0x00, 0x00, 0x00,  // key 3 — TextureOrientation
    0x03, 0x00, 0x00, 0x00,  // 3 bytes of data
    0x00, 0x01, 0x00,  // x: Right, y: Down, z: Out
  ]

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
    let lo = u32(8)
    let hi = u32(12)
    guard lo == rgba8888Lo, hi == rgba8888Hi else {
      throw ContractError(
        "",
        """
        unsupported pixel format \(String(hi, radix: 16)):\(String(lo, radix: 16)) \
        — this pipeline only handles uncompressed rgba8888.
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
      colourSpace: u32(16),
      channelType: channelType,
      // Height precedes width in PVR v3 — reversing them yields a plausible
      // page that is wrong in exactly the way nothing else catches.
      width: Int(u32(28)),
      height: Int(u32(24)),
      metaDataSize: Int(u32(48)))
  }

  /// Reads just the header, without pulling a 28 MB page into memory.
  public static func readHeader(ofFileAt url: URL) throws -> Header {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let prefix = try handle.read(upToCount: headerLength + 64) ?? Data()
    return try readHeader(prefix)
  }

  /// The RGBA8888 pixel block, top row first.
  public static func decodePixels(_ data: Data) throws -> (header: Header, pixels: [UInt8]) {
    let header = try readHeader(data)
    let start = header.pixelDataOffset
    let expected = header.pixelDataLength
    guard data.count == start + expected else {
      throw ContractError(
        "",
        """
        size mismatch: \(data.count) bytes, expected \(start + expected) \
        for \(header.width)×\(header.height).
        """)
    }
    return (header, [UInt8](data[(data.startIndex + start)...]))
  }

  // MARK: - Writing

  public static func header(
    width: Int,
    height: Int,
    premultiplied: Bool,
    sRGB: Bool
  ) -> Data {
    var out = Data()
    func append(_ value: UInt32) {
      withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) }
    }
    append(magic)
    append(premultiplied ? premultipliedFlag : 0)
    append(rgba8888Lo)
    append(rgba8888Hi)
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

  /// A complete page. Nothing volatile goes in, so two runs over the same
  /// pixels produce identical bytes.
  public static func encode(
    pixels: [UInt8],
    width: Int,
    height: Int,
    premultiplied: Bool = true,
    sRGB: Bool = true
  ) throws -> Data {
    guard pixels.count == width * height * 4 else {
      throw ContractError(
        "",
        "pixel buffer is \(pixels.count) bytes, expected \(width * height * 4) "
          + "for \(width)×\(height) rgba8888")
    }
    var out = header(
      width: width, height: height, premultiplied: premultiplied, sRGB: sRGB)
    out.append(contentsOf: pixels)
    return out
  }
}
