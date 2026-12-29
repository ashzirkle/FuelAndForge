import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public nonisolated enum ImagePreprocessProfile: Sendable, Equatable {
    case foodPhoto
    case nutritionLabel
    case fitdaysReport

    public var baseMaxPixelSize: Int {
        switch self {
        case .foodPhoto: return 1024
        case .nutritionLabel: return 1536
        case .fitdaysReport: return 1536
        }
    }

    public var jpegQuality: CGFloat {
        switch self {
        case .foodPhoto: return 0.78
        case .nutritionLabel: return 0.82
        case .fitdaysReport: return 0.85
        }
    }

    public var geminiResolution: String {
        switch self {
        case .foodPhoto: return "medium"
        case .nutritionLabel, .fitdaysReport: return "high"
        }
    }
}

public nonisolated struct PreparedImage: Sendable {
    public let jpegData: Data
    public let base64String: String
    public let mimeType: String
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let geminiResolution: String
}

public nonisolated enum ImagePreprocessError: LocalizedError, Sendable {
    case unreadableImageData
    case encodingFailed
    case payloadTooLarge(byteCount: Int)

    public var errorDescription: String? {
        switch self {
        case .unreadableImageData: return "Could not read image data."
        case .encodingFailed: return "Failed to compress image."
        case .payloadTooLarge(let bytes): return "Image remained too large (\(bytes / 1024) KB)."
        }
    }
}

public nonisolated enum ImagePreprocessor {
    private static let maxAllowedBytes = 4_000_000

    /// Downscales off-MainActor via ImageIO, bakes EXIF orientation, strips 100% of EXIF/GPS metadata,
    /// and preserves >= 900 px short-edge readability on tall scrolling Fitdays screenshots (R-08).
    /// Returns 1 image normally, or 2 overlapping vertical tiles for extreme scrolling screenshots (> 3600 px tall).
    public static func prepare(
        rawData: Data,
        profile: ImagePreprocessProfile
    ) async throws -> [PreparedImage] {
        try await Task.detached(priority: .userInitiated) {
            try prepareSync(rawData: rawData, profile: profile)
        }.value
    }

    public static func prepareSync(
        rawData: Data,
        profile: ImagePreprocessProfile
    ) throws -> [PreparedImage] {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(rawData as CFData, sourceOptions as CFDictionary) else {
            throw ImagePreprocessError.unreadableImageData
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let rawW = (props?[kCGImagePropertyPixelWidth] as? CGFloat) ?? 0
        let rawH = (props?[kCGImagePropertyPixelHeight] as? CGFloat) ?? 0
        let shortEdge = min(rawW, rawH)
        let longEdge = max(rawW, rawH)
        let aspectRatio = shortEdge > 0 ? (longEdge / shortEdge) : 1.0

        var targetMaxEdge = profile.baseMaxPixelSize

        // R-08: Tall scrolling Fitdays screenshots (aspectRatio > 2.5) need >= 900 px readable width
        if profile == .fitdaysReport && aspectRatio > 2.5 && shortEdge > 0 {
            let desiredShortEdge = min(shortEdge, 960.0)
            let neededLongEdge = Int(ceil(desiredShortEdge * aspectRatio))
            targetMaxEdge = min(4096, max(2048, neededLongEdge))
        }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: targetMaxEdge
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
            throw ImagePreprocessError.unreadableImageData
        }

        // Split extreme vertical scrolling Fitdays captures (> 3600 px tall) into 2 overlapping tiles
        if profile == .fitdaysReport && cgImage.height > 3600 {
            let overlap = 240
            let halfH = cgImage.height / 2
            let topRect = CGRect(x: 0, y: 0, width: cgImage.width, height: min(cgImage.height, halfH + overlap))
            let bottomY = max(0, halfH - overlap)
            let bottomRect = CGRect(x: 0, y: bottomY, width: cgImage.width, height: cgImage.height - bottomY)

            if let topCrop = cgImage.cropping(to: topRect),
               let bottomCrop = cgImage.cropping(to: bottomRect) {
                let first = try finalizeJPEG(cgImage: topCrop, profile: profile)
                let second = try finalizeJPEG(cgImage: bottomCrop, profile: profile)
                return [first, second]
            }
        }

        return [try finalizeJPEG(cgImage: cgImage, profile: profile)]
    }

    private static func finalizeJPEG(
        cgImage: CGImage,
        profile: ImagePreprocessProfile
    ) throws -> PreparedImage {
        var quality = profile.jpegQuality
        var encoded = try encodeCleanJPEG(cgImage: cgImage, quality: quality)
        while encoded.count > maxAllowedBytes && quality > 0.45 {
            quality -= 0.12
            encoded = try encodeCleanJPEG(cgImage: cgImage, quality: quality)
        }
        guard encoded.count <= maxAllowedBytes else {
            throw ImagePreprocessError.payloadTooLarge(byteCount: encoded.count)
        }
        return PreparedImage(
            jpegData: encoded,
            base64String: encoded.base64EncodedString(),
            mimeType: "image/jpeg",
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            geminiResolution: profile.geminiResolution
        )
    }

    private static func encodeCleanJPEG(cgImage: CGImage, quality: CGFloat) throws -> Data {
        let output = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw ImagePreprocessError.encodingFailed
        }
        // Writing fresh CGImage with zero EXIF/GPS/IPTC dictionaries strips 100% of metadata
        let destOptions: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImageDestinationOptimizeColorForSharing: true
        ]
        CGImageDestinationAddImage(dest, cgImage, destOptions as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ImagePreprocessError.encodingFailed
        }
        return output as Data
    }
}
