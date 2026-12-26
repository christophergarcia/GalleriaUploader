import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageNormalizerError: LocalizedError {
    case unreadableImage
    case conversionFailed

    var errorDescription: String? {
        switch self {
        case .unreadableImage:
            return "Could not read image data."
        case .conversionFailed:
            return "Could not convert image to JPEG for Galleria."
        }
    }
}

struct NormalizedImage: Sendable {
    let filename: String
    let mimeType: String
    let data: Data
    let thumbnailData: Data?
}

enum ImageNormalizer {
    static let directlySupportedExtensions: Set<String> = ["jpg", "jpeg", "png", "gif"]

    /// Normalizes any image (including HEIC, WebP, TIFF, RAW) into a Galleria-compatible
    /// image (JPEG, PNG, or GIF), preserving EXIF metadata when transcoding to JPEG.
    static func normalize(data: Data, originalFilename: String?) throws -> NormalizedImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else {
            throw ImageNormalizerError.unreadableImage
        }

        let sourceType = CGImageSourceGetType(source) as String?
        let extFromName = originalFilename
            .map { URL(fileURLWithPath: $0).pathExtension.lowercased() } ?? ""

        let thumbnail = makeThumbnail(from: source, maxPixelSize: 180)

        if let direct = directFormat(sourceType: sourceType, fileExtension: extFromName) {
            let safeName = sanitizeFilename(originalFilename, forcedExtension: direct.ext)
            return NormalizedImage(
                filename: safeName,
                mimeType: direct.mimeType,
                data: data,
                thumbnailData: thumbnail
            )
        }

        // Convert HEIC / HEIF / WebP / TIFF / RAW to high-quality JPEG while preserving EXIF metadata.
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw ImageNormalizerError.conversionFailed
        }

        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.92
        ]
        CGImageDestinationAddImageFromSource(destination, source, 0, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageNormalizerError.conversionFailed
        }

        let safeName = sanitizeFilename(originalFilename, forcedExtension: "jpg")
        return NormalizedImage(
            filename: safeName,
            mimeType: "image/jpeg",
            data: output as Data,
            thumbnailData: thumbnail
        )
    }

    static func sanitizeFilename(_ rawName: String?, forcedExtension: String) -> String {
        let baseRaw: String
        if let rawName, !rawName.isEmpty {
            baseRaw = URL(fileURLWithPath: rawName).deletingPathExtension().lastPathComponent
        } else {
            baseRaw = ""
        }

        let cleaned = baseRaw
            .replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) || $0 == " " }
            .map(String.init)
            .joined()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")

        let finalBase: String
        if cleaned.isEmpty {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd HHmmss"
            finalBase = "Photo \(formatter.string(from: Date()))"
        } else {
            finalBase = cleaned.prefix(80).trimmingCharacters(in: .whitespaces)
        }

        let cleanExt = forcedExtension.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let safeExt = directlySupportedExtensions.contains(cleanExt) ? cleanExt : "jpg"
        return "\(finalBase).\(safeExt)"
    }

    private static func directFormat(sourceType: String?, fileExtension: String) -> (ext: String, mimeType: String)? {
        if let sourceType {
            if sourceType == UTType.jpeg.identifier {
                return (fileExtension == "jpeg" ? "jpeg" : "jpg", "image/jpeg")
            }
            if sourceType == UTType.png.identifier {
                return ("png", "image/png")
            }
            if sourceType == UTType.gif.identifier {
                return ("gif", "image/gif")
            }
        }
        return nil
    }

    private static func makeThumbnail(from source: CGImageSource, maxPixelSize: Int) -> Data? {
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        let output = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            output as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgThumb, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return output as Data
    }
}
