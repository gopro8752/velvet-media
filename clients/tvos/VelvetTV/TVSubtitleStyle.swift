import AVFoundation
import UIKit

/// Use the same apparent size at 1080p and 4K. The UIKit surface is in points.
enum TVSubtitleStyle {
    static let heightPercent: CGFloat = 3.0

    static func textSize(in bounds: CGRect) -> CGFloat {
        max(1, min(bounds.height, bounds.width * 9 / 16) * heightPercent / 100)
    }

    static func apply(to item: AVPlayerItem) {
        // Provide a base size. The viewer's accessibility overrides still apply.
        if let rule = AVTextStyleRule(textMarkupAttributes: [
            kCMTextMarkupAttribute_BaseFontSizePercentageRelativeToVideoHeight as String: heightPercent
        ]) {
            item.textStyleRules = [rule]
        }
    }

    /// DVD/PGS captions are images. The decoder sometimes knows the pixels
    /// but has no canvas for positioning, so its placeholder is not a real
    /// aspect ratio. Use the original pixels in that case.
    static func bitmapFrame(position: CGRect, canvas: CGSize, pixels: CGSize,
                            video: CGRect, bounds: CGRect, forced: Bool, coded: CGSize = .zero) -> CGRect {
        let known = canvas.width > 0 && canvas.height > 0
        // Apply the coded aspect ratio before scaling to the display. DVD
        // sources in particular can have non-square pixels.
        let codedAspect = coded.width > 0 && coded.height > 0 ? coded.width / coded.height
            : video.width / max(video.height, 1)
        let height = known ? video.height * codedAspect * canvas.height / canvas.width : video.height
        let authored = CGRect(x: video.minX + position.minX * video.width,
                              y: video.midY + (position.minY - 0.5) * height,
                              width: position.width * video.width, height: position.height * height)
        // Leave signs and other authored overlays in place.
        if known && (forced || position.midY < 0.60) { return authored }
        let source = known ? authored.size : pixels
        guard source.width > 0, source.height > 0, !bounds.isEmpty else { return authored }
        let maxWidth = min(bounds.width * 0.72, video.width)
        let maxHeight = bounds.height * (known ? 0.085 : 0.055)
        let fit = min(maxWidth / source.width, maxHeight / source.height)
        let scale = known ? min(1, fit) : fit
        let size = CGSize(width: source.width * scale, height: source.height * scale)
        let center = known ? authored.midX : bounds.midX
        let bottom = known ? authored.maxY : bounds.minY + bounds.height * 0.92
        let x = min(max(center - size.width / 2, bounds.minX), bounds.maxX - size.width)
        let y = min(max(bottom - size.height, bounds.minY), bounds.maxY - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}
