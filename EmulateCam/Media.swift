import AVFoundation
import CoreVideo
import Photos
import SwiftUI
import UIKit

// MARK: - Sharing

enum ShareItem: Identifiable {
    case image(UIImage)
    case video(URL)

    var id: String {
        switch self {
        case .image: return "image-\(UUID().uuidString)"
        case .video(let url): return "video-\(url.lastPathComponent)"
        }
    }

    var activityItems: [Any] {
        switch self {
        case .image(let image): return [image]
        case .video(let url): return [url]
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

// MARK: - Photo library

enum Library {
    static func save(image: UIImage) async -> Bool {
        guard let data = image.jpegData(compressionQuality: 0.92) else { return false }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(UUID().uuidString).jpg")
        do {
            try data.write(to: url)
        } catch {
            return false
        }

        return await perform {
            _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
        }
    }

    static func save(video url: URL) async -> Bool {
        await perform {
            _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }

    private static func perform(_ change: @escaping () -> Void) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            PHPhotoLibrary.shared().performChanges(change) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }
}

// MARK: - Video recorder

/// Turns a still picture into a short clip with a slow zoom, so it reads as a live camera.
enum Recorder {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func videoSize(for photo: UIImage) -> CGSize {
        let maxSide: CGFloat = 1080
        let size = photo.size

        var result: CGSize = size.width >= size.height
            ? CGSize(width: maxSide, height: maxSide * size.height / max(size.width, 1))
            : CGSize(width: maxSide * size.width / max(size.height, 1), height: maxSide)

        // H.264 wants even dimensions.
        result.width = max(2, (result.width / 2).rounded() * 2)
        result.height = max(2, (result.height / 2).rounded() * 2)
        return result
    }

    static func record(frames image: UIImage, seconds: Double = 5, fps: Int32 = 24) async throws -> URL {
        let size = videoSize(for: image)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("emulcam-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: url)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height)
        ])
        input.expectsMediaDataInRealTime = false

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height)
            ]
        )

        guard writer.canAdd(input) else {
            throw Failure(message: "This device could not start the video encoder.")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw Failure(message: writer.error?.localizedDescription ?? "The video encoder did not start.")
        }
        writer.startSession(atSourceTime: .zero)

        let total = Int(seconds * Double(fps))
        for index in 0..<total {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 3_000_000)
            }

            let progress = total > 1 ? CGFloat(index) / CGFloat(total - 1) : 0
            guard let buffer = pixelBuffer(
                pool: adaptor.pixelBufferPool,
                source: image,
                zoom: 1 + 0.08 * progress
            ) else { continue }

            let time = CMTime(value: CMTimeValue(index), timescale: fps)
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw Failure(message: writer.error?.localizedDescription ?? "The video could not be written.")
            }
        }

        input.markAsFinished()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            writer.finishWriting { continuation.resume() }
        }
        guard writer.status == .completed else {
            throw Failure(message: writer.error?.localizedDescription ?? "The video could not be saved.")
        }

        return url
    }

    private static func pixelBuffer(pool: CVPixelBufferPool?, source: UIImage, zoom: CGFloat) -> CVPixelBuffer? {
        guard let pool else { return nil }

        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
              let buffer = buffer else { return nil }

        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let context = CGContext(
                data: base,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue
              ),
              let cgImage = source.cgImage
        else { return nil }

        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)

        let scaledWidth = CGFloat(width) * zoom
        let scaledHeight = CGFloat(height) * zoom
        context.draw(
            cgImage,
            in: CGRect(
                x: (CGFloat(width) - scaledWidth) / 2,
                y: (CGFloat(height) - scaledHeight) / 2,
                width: scaledWidth,
                height: scaledHeight
            )
        )

        return buffer
    }
}

extension UIImage {
    /// Aspect fill into an exact pixel size.
    func filled(in size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in
            let scale = max(size.width / self.size.width, size.height / self.size.height)
            let width = self.size.width * scale
            let height = self.size.height * scale
            self.draw(in: CGRect(
                x: (size.width - width) / 2,
                y: (size.height - height) / 2,
                width: width,
                height: height
            ))
        }
    }
}
