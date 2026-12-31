// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// The file of a page: a PVR v3 container, plain or packed with LZFSE.
///
/// A packed page is one LZFSE stream, which any LZFSE tool turns into the plain
/// container. Its first block is an uncompressed one that holds the header, and
/// the blocks after it hold the pixels. So a reader can check a page before it
/// unpacks anything, also where there is no LZFSE, and it can unpack the pixels
/// to the place where it wants them.
public struct PageFile {
  public let header: PVR.Header
  public let isPacked: Bool
  /// What follows the header: the pixels, or an LZFSE stream of them.
  private let body: Data

  /// Whether a file has the name of such a page, and not that of an image.
  public static func isPage(_ url: URL) -> Bool {
    ["pvr", "lzfse"].contains(url.pathExtension.lowercased())
  }

  /// Whether a file starts like a PVR container or an LZFSE stream.
  static func isPage(_ start: Data) -> Bool {
    start.starts(with: PVR.magicBytes) || start.starts(with: lzfseBytes)
  }

  /// The characters that the names of all LZFSE blocks start with.
  private static let lzfseBytes = Data("bvx".utf8)

  public init(contentsOf url: URL) throws {
    try self.init(Data(contentsOf: url, options: .mappedIfSafe))
  }

  public init(_ data: Data) throws {
    (header, isPacked) = try Self.readHeader(data)
    let start = (isPacked ? LZFSE.plainBlockHeaderLength : 0) + header.pixelDataOffset
    guard data.count >= start else {
      throw ContractError("", "file ends inside its header")
    }
    body = data.dropFirst(start)
  }

  /// Reads the header alone; `data` can be the first bytes of the file.
  public static func readHeader(_ data: Data) throws -> (header: PVR.Header, isPacked: Bool) {
    guard data.starts(with: lzfseBytes) else { return (try PVR.readHeader(data), false) }
    let block = data.dropFirst(LZFSE.plainBlockHeaderLength)
    guard data.starts(with: Data(LZFSE.plainBlockName.utf8)),
      block.starts(with: PVR.magicBytes)
    else {
      throw ContractError(
        "",
        """
        is packed with LZFSE, but its first block is not the plain one with the \
        PVR header alone. Unpack it, and pack it with `atlaspack convert`.
        """)
    }
    let header = try PVR.readHeader(block)
    guard data.number(at: 4) == header.pixelDataOffset else {
      throw ContractError("", "the first block of its LZFSE stream is not its header")
    }
    return (header, true)
  }

  /// The bytes its pixels take when they are unpacked, without unpacking them.
  public func pixelByteCount() throws -> Int {
    isPacked ? try LZFSE.unpackedSize(of: body) : body.count
  }

  /// The pixels in the header's format, top row first. Those of a packed page
  /// take `LZFSE.isAvailable`.
  public func pixels() throws -> Data {
    let pixels = isPacked ? try LZFSE.unpack(body) : body
    guard pixels.count == header.pixelDataLength else {
      throw ContractError(
        "",
        """
        holds \(pixels.count) bytes of pixels, and \(header.size.description) in \
        \(header.format.rawValue) are \(header.pixelDataLength)
        """)
    }
    return pixels
  }

  /// Packs a plain container.
  public static func pack(_ container: Data) throws -> Data {
    let start = try PVR.readHeader(container).pixelDataOffset
    return LZFSE.plainBlock(container.prefix(start))
      + (try LZFSE.pack(container.dropFirst(start)))
  }
}
