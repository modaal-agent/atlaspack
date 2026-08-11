// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// Just enough PNG to read a file's dimensions without decoding it.
///
/// `verify` needs source-sprite and page dimensions on every platform, and the
/// IHDR chunk sits at a fixed offset right behind the signature — so this stays
/// in the portable module while anything that touches actual pixels lives in
/// AtlasPackImaging. It doubles as the encrypted-sheet check: a page whose
/// header is neither PNG nor PVR is exactly what `contentProtection` produces.
public enum PNG {
  public static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

  public struct Header: Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var bitDepth: Int
    public var colorType: Int

    public var size: PixelSize { PixelSize(w: width, h: height) }
    /// Colour types 4 and 6 are greyscale+alpha and truecolour+alpha.
    public var hasAlpha: Bool { colorType == 4 || colorType == 6 }
  }

  public static func readHeader(_ data: Data) throws -> Header {
    // 8 signature + 4 length + 4 "IHDR" + 13 IHDR payload.
    guard data.count >= 33 else {
      throw ContractError("", "file is too small to hold a PNG header")
    }
    let bytes = [UInt8](data.prefix(33))
    guard Array(bytes[0..<8]) == signature else {
      throw ContractError("", "not a PNG file")
    }
    guard Array(bytes[12..<16]) == [UInt8]("IHDR".utf8) else {
      throw ContractError("", "malformed PNG: first chunk is not IHDR")
    }
    func u32(_ offset: Int) -> Int {
      Int(bytes[offset]) << 24 | Int(bytes[offset + 1]) << 16
        | Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
    }
    let width = u32(16)
    let height = u32(20)
    guard width > 0, height > 0 else {
      throw ContractError("", "malformed PNG: zero dimension")
    }
    return Header(
      width: width, height: height, bitDepth: Int(bytes[24]), colorType: Int(bytes[25]))
  }

  public static func readHeader(ofFileAt url: URL) throws -> Header {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let prefix = try handle.read(upToCount: 64) ?? Data()
    return try readHeader(prefix)
  }
}

/// Dimensions of a page or sprite file, whichever container it is in.
public enum ImageHeader {
  public static func size(ofFileAt url: URL) throws -> PixelSize {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let prefix = try handle.read(upToCount: PVR.headerLength + 64) ?? Data()

    if prefix.count >= 8, Array(prefix.prefix(8)) == PNG.signature {
      return try PNG.readHeader(prefix).size
    }
    if prefix.count >= 4 {
      let magic = prefix.withUnsafeBytes { raw in
        raw.loadUnaligned(fromByteOffset: raw.startIndex, as: UInt32.self).littleEndian
      }
      if magic == PVR.magic { return try PVR.readHeader(prefix).size }
    }
    throw ContractError(
      url.lastPathComponent,
      """
      is neither a PNG nor a PVR v3 file. If it came out of TexturePacker with \
      a content-protection key set, the sheet is encrypted and every tool \
      downstream — this one included — reads noise.
      """)
  }
}
