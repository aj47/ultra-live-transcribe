import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Captures a downscaled still of the main display so the co-host can see what
/// the audience sees. The image is JPEG encoded because the co-host sends one
/// every analysis interval and a full-resolution PNG would dominate the prompt.
public struct ScreenCapturer: Sendable {
    public enum CaptureError: Error, LocalizedError, Sendable {
        case noDisplay
        case encodingFailed

        public var errorDescription: String? {
            switch self {
            case .noDisplay: "No shareable display was available to capture."
            case .encodingFailed: "The screenshot could not be JPEG encoded."
            }
        }
    }

    /// Longest edge of the captured image, in pixels. Large enough for on-screen
    /// text to survive downscaling, small enough to stay cheap every interval.
    public static let defaultMaxDimension = 1024
    public static let defaultQuality = 0.6

    private let maxDimension: Int
    private let quality: Double

    public init(
        maxDimension: Int = ScreenCapturer.defaultMaxDimension,
        quality: Double = ScreenCapturer.defaultQuality
    ) {
        self.maxDimension = max(64, maxDimension)
        self.quality = min(max(quality, 0.1), 1.0)
    }

    /// Captures the main display, excluding this app's own windows so the
    /// control panel never becomes the subject of the analysis.
    public func captureMainDisplay() async throws -> PiAgentProcess.ImageAttachment {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: true
        )
        let mainDisplayID = CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == mainDisplayID })
            ?? content.displays.first else {
            throw CaptureError.noDisplay
        }

        let ownApplications = content.applications.filter {
            $0.bundleIdentifier == Bundle.main.bundleIdentifier
        }
        let filter = SCContentFilter(
            display: display,
            excludingApplications: ownApplications,
            exceptingWindows: []
        )

        let size = Self.scaledSize(
            width: display.width,
            height: display.height,
            maxDimension: maxDimension
        )
        let configuration = SCStreamConfiguration()
        configuration.width = size.width
        configuration.height = size.height
        configuration.showsCursor = true

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: configuration
        )
        return try Self.encodeJPEG(image, quality: quality)
    }

    /// Fits the display into `maxDimension` on its longest edge without upscaling.
    static func scaledSize(width: Int, height: Int, maxDimension: Int) -> (width: Int, height: Int) {
        let longest = max(width, height)
        guard longest > 0 else { return (maxDimension, maxDimension) }
        guard longest > maxDimension else { return (width, height) }
        let scale = Double(maxDimension) / Double(longest)
        return (
            width: max(1, Int((Double(width) * scale).rounded())),
            height: max(1, Int((Double(height) * scale).rounded()))
        )
    }

    static func encodeJPEG(
        _ image: CGImage,
        quality: Double
    ) throws -> PiAgentProcess.ImageAttachment {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw CaptureError.encodingFailed
        }
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else {
            throw CaptureError.encodingFailed
        }
        return PiAgentProcess.ImageAttachment(
            base64Data: (data as Data).base64EncodedString(),
            mimeType: "image/jpeg",
            pixelWidth: image.width,
            pixelHeight: image.height
        )
    }
}
