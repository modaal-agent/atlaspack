// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

#if canImport(ImageIO)

  import AppleTextureEncoder
  import AtlasPackCore
  import Foundation

  /// ASTC blocks of 4×4 pixels, made and read by the texture library of macOS.
  enum ASTC {
    /// 16 bytes, with the alignment the library asks for.
    private typealias Block = SIMD4<UInt32>

    /// The blocks of an image, row by row. Pixels past its edge repeat the
    /// last ones.
    static func encode(_ image: RGBAImage) throws -> Data {
      var blocks = [Block](
        repeating: .zero,
        count: PixelFormat.astc4x4.byteCount(image.size) / MemoryLayout<Block>.size)
      var pixels = image.pixels
      let error = try withBuffers(&blocks, &pixels, size: image.size) { encoder, blocks, texels in
        // No threshold: the library tries every encoding it knows for a block
        // and takes the best.
        at_encoder_compress_texels(encoder, &texels, &blocks, 0, at_flags_default)
      }
      guard error >= 0 else {
        throw ContractError("", "the texture library could not make ASTC blocks: error \(error)")
      }
      return blocks.withUnsafeBytes { Data($0) }
    }

    static func decode(_ data: Data, size: PixelSize) throws -> RGBAImage {
      var blocks = [Block](repeating: .zero, count: data.count / MemoryLayout<Block>.size)
      blocks.withUnsafeMutableBytes { _ = data.copyBytes(to: $0) }
      var image = RGBAImage(width: size.w, height: size.h)
      let error = try withBuffers(&blocks, &image.pixels, size: size) { encoder, blocks, texels in
        at_encoder_decompress_texels(encoder, &blocks, &texels, at_flags_default)
      }
      guard error == at_error_success else {
        throw ContractError("", "the texture library could not read the ASTC blocks: error \(error)")
      }
      return image
    }

    private static func withBuffers<Result>(
      _ blocks: inout [Block], _ pixels: inout [UInt8], size: PixelSize,
      _ body: (at_encoder_t, inout at_block_buffer_t, inout at_texel_region_t) -> Result
    ) throws -> Result {
      guard
        let encoder = at_encoder_create(
          at_texel_format_rgba8_unorm, at_alpha_premultiplied, at_block_format_astc_4x4_ldr,
          at_alpha_premultiplied, nil)
      else { throw ContractError("", "the texture library has no encoder for ASTC 4×4") }
      return blocks.withUnsafeMutableBytes { blocks in
        pixels.withUnsafeMutableBytes { pixels in
          var blockBuffer = at_block_buffer_t(
            blocks: blocks.baseAddress!, rowBytes: (size.w + 3) / 4 * MemoryLayout<Block>.size,
            sliceBytes: blocks.count)
          var texels = at_texel_region_t(
            texels: pixels.baseAddress!,
            validSize: at_size_t(x: UInt32(size.w), y: UInt32(size.h), z: 1),
            rowBytes: size.w * 4, sliceBytes: pixels.count)
          return body(encoder, &blockBuffer, &texels)
        }
      }
    }
  }

#endif
