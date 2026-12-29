// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import UIKit
import AVFoundation

/// Renders inline media previews asynchronously with bounded parallelism and an in-memory cache.
/// Mirrors upstream `MediaRenderer.kt` for images, videos, audio cards, placeholders, and missing files.
public final class MediaRenderer: @unchecked Sendable {
    public static let shared = MediaRenderer()

    private let cache = NSCache<NSString, UIImage>()
    private let decodeSemaphore = DispatchSemaphore(value: 2)
    private var activeTasks: [String: Task<UIImage, Never>] = [:]
    private let taskLock = NSLock()

    public init(cacheLimitBytes: Int = 32 * 1024 * 1024) {
        cache.totalCostLimit = cacheLimitBytes
    }

    /// Cheap stand-in shown until the real preview image loads.
    public static func placeholderSize(kind: MediaKind, width: CGFloat) -> CGSize {
        let w = max(120, width)
        let h: CGFloat = (kind == .audio) ? 68 : (w * 9.0 / 16.0)
        return CGSize(width: w, height: h)
    }

    public static func placeholderImage(kind: MediaKind, width: CGFloat, dark: Bool, accent: UIColor = UIColor(red: 0.06, green: 0.38, blue: 0.97, alpha: 1)) -> UIImage {
        let size = placeholderSize(kind: kind, width: width)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 16)
            let fill = dark ? UIColor.white.withAlphaComponent(0.07) : UIColor.black.withAlphaComponent(0.11)
            fill.setFill()
            path.fill()
            if kind == .audio {
                let circleRect = CGRect(x: 14, y: (size.height - 40) / 2, width: 40, height: 40)
                accent.withAlphaComponent(0.75).setFill()
                UIBezierPath(ovalIn: circleRect).fill()
            }
        }
    }

    /// Renders the full preview for a media file (image, video frame + play/duration overlay, or audio/missing card).
    public func render(
        fileURL: URL,
        kind: MediaKind,
        label: String?,
        width: CGFloat,
        dark: Bool,
        accent: UIColor
    ) async -> UIImage {
        let key = "media:\(fileURL.lastPathComponent):\(kind.rawValue):\(Int(width)):\(dark)"
        if let cached = cache.object(forKey: key as NSString) {
            return cached
        }

        let exists = FileManager.default.fileExists(atPath: fileURL.path)
        if !exists {
            let missing = Self.cardImage(
                width: width,
                dark: dark,
                accent: accent,
                title: "Missing \(label ?? kind.typeName)",
                subtitle: nil,
                kind: kind
            )
            cache.setObject(missing, forKey: key as NSString, cost: Self.byteCost(missing))
            return missing
        }

        switch kind {
        case .image:
            let cacheKey = "img:\(fileURL.lastPathComponent):\(Int(width))"
            if let cached = cache.object(forKey: cacheKey as NSString) {
                cache.setObject(cached, forKey: key as NSString, cost: Self.byteCost(cached))
                return cached
            }
            if let decoded = await decodeImageAsync(fileURL: fileURL, maxWidth: width) {
                let rounded = Self.roundImage(decoded, radius: 14)
                cache.setObject(rounded, forKey: cacheKey as NSString, cost: Self.byteCost(rounded))
                cache.setObject(rounded, forKey: key as NSString, cost: Self.byteCost(rounded))
                return rounded
            }
            return Self.cardImage(width: width, dark: dark, accent: accent, title: label ?? "Image", subtitle: nil, kind: kind)

        case .video:
            let cacheKey = "vid:\(fileURL.lastPathComponent):\(Int(width))"
            if let cached = cache.object(forKey: cacheKey as NSString) {
                cache.setObject(cached, forKey: key as NSString, cost: Self.byteCost(cached))
                return cached
            }
            let durationText = await Self.videoDurationText(url: fileURL)
            if let frame = await videoFrameAsync(fileURL: fileURL, maxWidth: width) {
                let card = Self.videoCardImage(frame: frame, duration: durationText)
                cache.setObject(card, forKey: cacheKey as NSString, cost: Self.byteCost(card))
                cache.setObject(card, forKey: key as NSString, cost: Self.byteCost(card))
                return card
            }
            return Self.cardImage(width: width, dark: dark, accent: accent, title: label ?? "Video", subtitle: durationText, kind: kind)

        case .audio:
            let durationText = await Self.videoDurationText(url: fileURL)
            let card = Self.cardImage(
                width: width,
                dark: dark,
                accent: accent,
                title: label ?? "Audio",
                subtitle: durationText,
                kind: .audio
            )
            cache.setObject(card, forKey: key as NSString, cost: Self.byteCost(card))
            return card
        }
    }

    /// Decodes an image scaled down to at most `maxWidth` points using ImageIO for low memory usage.
    public func decodeImage(fileURL: URL, maxWidth: CGFloat) async -> UIImage? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                self.decodeSemaphore.wait()
                defer { self.decodeSemaphore.signal() }
                continuation.resume(returning: Self.downsampleImage(fileURL: fileURL, maxWidth: maxWidth))
            }
        }
    }

    private func decodeImageAsync(fileURL: URL, maxWidth: CGFloat) async -> UIImage? {
        await decodeImage(fileURL: fileURL, maxWidth: maxWidth)
    }

    private func videoFrameAsync(fileURL: URL, maxWidth: CGFloat) async -> UIImage? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                self.decodeSemaphore.wait()
                defer { self.decodeSemaphore.signal() }
                let asset = AVURLAsset(url: fileURL)
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                let scale = UIScreen.main.scale
                let maxPx = maxWidth * scale
                gen.maximumSize = CGSize(width: maxPx, height: maxPx * 9.0 / 16.0)
                let time = CMTime(seconds: 0.01, preferredTimescale: 600)
                do {
                    let cg = try gen.copyCGImage(at: time, actualTime: nil)
                    continuation.resume(returning: UIImage(cgImage: cg))
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    public static func videoDurationSeconds(url: URL) async -> Double? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return nil }
        let secs = CMTimeGetSeconds(duration)
        guard secs.isFinite, secs >= 0 else { return nil }
        return secs
    }

    public static func videoDurationText(url: URL) async -> String? {
        guard let secs = await videoDurationSeconds(url: url) else { return nil }
        return formatClock(Int(secs))
    }

    public static func formatClock(_ totalSeconds: Int) -> String {
        let safe = max(0, totalSeconds)
        return String(format: "%d:%02d", safe / 60, safe % 60)
    }

    public static func formatBytes(_ bytes: Int64) -> String {
        if bytes < 1024 {
            return "\(bytes) B"
        } else if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0)
        } else {
            return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
        }
    }

    // MARK: - CoreGraphics Drawing Helpers

    private static func downsampleImage(fileURL: URL, maxWidth: CGFloat) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithURL(fileURL as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let maxPixel = max(64.0, maxWidth * UIScreen.main.scale)
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    private static func roundImage(_ image: UIImage, radius: CGFloat) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = image.scale
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            UIBezierPath(roundedRect: rect, cornerRadius: radius).addClip()
            image.draw(in: rect)
        }
    }

    private static func videoCardImage(frame: UIImage, duration: String?) -> UIImage {
        let size = frame.size
        guard size.width > 0, size.height > 0 else { return frame }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = frame.scale
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: size)
            UIBezierPath(roundedRect: rect, cornerRadius: 14).addClip()
            frame.draw(in: rect)

            let cx = size.width / 2
            let cy = size.height / 2
            let r: CGFloat = 28
            UIColor.black.withAlphaComponent(0.55).setFill()
            UIBezierPath(ovalIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)).fill()

            let triSize = r * 0.45
            let tri = UIBezierPath()
            tri.move(to: CGPoint(x: cx - triSize * 0.7, y: cy - triSize))
            tri.addLine(to: CGPoint(x: cx + triSize, y: cy))
            tri.addLine(to: CGPoint(x: cx - triSize * 0.7, y: cy + triSize))
            tri.close()
            UIColor.white.setFill()
            tri.fill()

            if let duration = duration, !duration.isEmpty {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NoteFonts.uiFont(id: "geist_mono", size: 12),
                    .foregroundColor: UIColor.white
                ]
                let textSize = (duration as NSString).size(withAttributes: attrs)
                let pad: CGFloat = 8
                let pillRect = CGRect(
                    x: size.width - textSize.width - pad * 3,
                    y: size.height - 28 - pad,
                    width: textSize.width + pad * 2,
                    height: 22
                )
                UIColor.black.withAlphaComponent(0.55).setFill()
                UIBezierPath(roundedRect: pillRect, cornerRadius: 10).fill()
                (duration as NSString).draw(at: CGPoint(x: pillRect.minX + pad, y: pillRect.midY - textSize.height / 2), withAttributes: attrs)
            }
        }
    }

    public static func cardImage(
        width: CGFloat,
        dark: Bool,
        accent: UIColor,
        title: String,
        subtitle: String?,
        kind: MediaKind
    ) -> UIImage {
        let size = placeholderSize(kind: kind, width: width)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let rect = CGRect(origin: .zero, size: size)
            let radius: CGFloat = 18
            let fill = dark ? UIColor.white.withAlphaComponent(0.16) : UIColor.white.withAlphaComponent(0.60)
            fill.setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: radius).fill()

            let border = dark ? UIColor.white.withAlphaComponent(0.20) : UIColor.black.withAlphaComponent(0.16)
            border.setStroke()
            let strokePath = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius)
            strokePath.lineWidth = 1
            strokePath.stroke()

            let cy = size.height / 2
            let cx: CGFloat = 34
            accent.setFill()
            UIBezierPath(ovalIn: CGRect(x: cx - 20, y: cy - 20, width: 40, height: 40)).fill()

            let glyphColor = UIColor.white
            if kind == .image {
                glyphColor.setFill()
                UIBezierPath(rect: CGRect(x: cx - 7, y: cy - 7, width: 14, height: 14)).fill()
            } else {
                let t = UIBezierPath()
                t.move(to: CGPoint(x: cx - 5.6, y: cy - 8))
                t.addLine(to: CGPoint(x: cx + 8, y: cy))
                t.addLine(to: CGPoint(x: cx - 5.6, y: cy + 8))
                t.close()
                glyphColor.setFill()
                t.fill()
            }

            let textLeft = cx + 32
            let maxTextWidth = max(40, width - textLeft - 16)
            let titleColor = dark ? UIColor.white : UIColor(red: 24 / 255, green: 24 / 255, blue: 27 / 255, alpha: 1)
            let titleFont = NoteFonts.uiFont(id: "inter", size: 15)
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: titleFont,
                .foregroundColor: titleColor
            ]
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingMiddle
            let mutableTitle = NSMutableAttributedString(string: title, attributes: titleAttrs)
            mutableTitle.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: mutableTitle.length))
            let clipped = title.count > 42 ? String(title.prefix(40)) + "…" : title
            let shownTitle = NSAttributedString(string: clipped, attributes: titleAttrs)

            if let subtitle = subtitle {
                shownTitle.draw(in: CGRect(x: textLeft, y: cy - 19, width: maxTextWidth, height: 20))
                let subAttrs: [NSAttributedString.Key: Any] = [
                    .font: NoteFonts.uiFont(id: "geist_mono", size: 12),
                    .foregroundColor: dark ? UIColor.white.withAlphaComponent(0.67) : titleColor.withAlphaComponent(0.63)
                ]
                (subtitle as NSString).draw(in: CGRect(x: textLeft, y: cy + 3, width: maxTextWidth, height: 16), withAttributes: subAttrs)
            } else {
                let h = shownTitle.size().height
                shownTitle.draw(in: CGRect(x: textLeft, y: cy - h / 2, width: maxTextWidth, height: h))
            }
        }
    }

    private static func byteCost(_ image: UIImage) -> Int {
        guard let cg = image.cgImage else { return 1024 }
        return cg.bytesPerRow * cg.height
    }
}
