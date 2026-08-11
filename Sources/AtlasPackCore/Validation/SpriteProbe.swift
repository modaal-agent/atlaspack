// Copyright (c) 2026 Modaal.dev
// Licensed under the MIT License. See LICENSE file for details.

import Foundation

/// What the validator needs to know about an image file.
///
/// Split out so `verify`'s rules live in the portable module while the checks
/// that genuinely need pixels stay optional. `opaqueBounds` returns nil where
/// no decoder is available, and the validator *says so* in its output rather
/// than quietly reporting a clean run — the one thing this tool must not do is
/// that it never imply coverage it does not have.
public protocol SpriteProbe: Sendable {
  /// Whether `opaqueBounds` can actually answer. Drives the note that tells
  /// the reader which checks did not run on this platform.
  var canInspectPixels: Bool { get }

  func size(ofFileAt url: URL) throws -> PixelSize

  /// Bounding box of pixels whose alpha is at or above `alphaThreshold`,
  /// or nil if this platform cannot decode pixels. A fully transparent image
  /// yields an empty rect.
  func opaqueBounds(ofFileAt url: URL, alphaThreshold: UInt8) throws -> PixelRect?
}

/// Reads dimensions out of PNG/PVR headers and decodes nothing.
/// The only probe available where ImageIO is not.
public struct HeaderOnlySpriteProbe: SpriteProbe {
  public init() {}

  public var canInspectPixels: Bool { false }

  public func size(ofFileAt url: URL) throws -> PixelSize {
    try ImageHeader.size(ofFileAt: url)
  }

  public func opaqueBounds(ofFileAt url: URL, alphaThreshold: UInt8) throws -> PixelRect? {
    nil
  }
}
