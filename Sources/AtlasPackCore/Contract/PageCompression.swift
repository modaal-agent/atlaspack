// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// How the pixels of an atlas's pages are stored, under the names that
/// `--compression` and `atlaspack.json` have for it.
public enum PageCompression: String, CaseIterable, Sendable {
  /// RGBA pixels, packed with LZFSE. Every pixel comes back as it was.
  case lzfse
  /// Blocks of 4×4 pixels in the ASTC format, packed with LZFSE: about half as
  /// large, and close to the picture they were made from.
  case astc4x4
  /// RGBA pixels as they are.
  case none

  /// All of them, for a sentence: "lzfse, astc4x4 or none".
  public static let names = "lzfse, astc4x4 or none"

  public var format: PixelFormat { self == .astc4x4 ? .astc4x4 : .rgba8888 }
  public var isPacked: Bool { self != .none }

  /// The extension of a page's file: `Backgrounds.1.pvr.lzfse`.
  public var fileExtension: String { isPacked ? "pvr.lzfse" : "pvr" }

  /// The contract that a reader of such a page has to know.
  public var contractVersion: String { isPacked ? "1.1" : "1.0" }
}

/// What the pixels of a page are, under the name the map has for it in
/// `meta.format`.
public enum PixelFormat: String, CaseIterable, Sendable {
  case rgba8888 = "RGBA8888"
  case astc4x4 = "ASTC_4x4"

  /// The name of the format in a PVR v3 header.
  var pvrCode: UInt64 {
    switch self {
    case .rgba8888: return 0x0808_0808_6162_6772  // "rgba", then 8/8/8/8
    case .astc4x4: return 27
    }
  }

  /// The side of the square of pixels that is stored as one.
  public var blockSide: Int { self == .astc4x4 ? 4 : 1 }

  /// The bytes that a page of this size takes.
  public func byteCount(_ size: PixelSize) -> Int {
    let columns = (size.w + blockSide - 1) / blockSide
    let rows = (size.h + blockSide - 1) / blockSide
    return columns * rows * (self == .astc4x4 ? 16 : 4)
  }
}
