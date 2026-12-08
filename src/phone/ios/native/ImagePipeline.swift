// Pictures for the native Home: fetched once (an on-disk cache), decoded and scaled down to the size they are shown at
// off the main thread (ImageIO's thumbnails, decoded at once), kept in memory by URL and size. The main thread only
// ever gets a picture ready to draw, so a row scrolling in costs it nothing.
import ImageIO
import SwiftUI
import UIKit

final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    private let memory = NSCache<NSString, UIImage>()
    private let session: URLSession
    private let decodeQueue = DispatchQueue(label: "sb.native.decode", qos: .userInitiated, attributes: .concurrent)

    private init() {
        memory.totalCostLimit = 120 * 1024 * 1024
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 300 << 20, diskPath: "sb-native-images")
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.timeoutIntervalForRequest = 20
        session = URLSession(configuration: cfg)
    }

    private static func key(_ url: URL, _ px: Int) -> NSString { "\(px)|\(url.absoluteString)" as NSString }

    func cached(_ url: URL, maxPixel: Int) -> UIImage? { memory.object(forKey: Self.key(url, maxPixel)) }

    func image(_ url: URL, maxPixel: Int) async -> UIImage? {
        if let hit = cached(url, maxPixel: maxPixel) { return hit }
        guard let (data, _) = try? await session.data(from: url), !Task.isCancelled else { return nil }
        let img: UIImage? = await withCheckedContinuation { k in
            decodeQueue.async { k.resume(returning: Self.decode(data, maxPixel: maxPixel)) }
        }
        if let img {
            let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
            memory.setObject(img, forKey: Self.key(url, maxPixel), cost: cost)
        }
        return img
    }

    private static func decode(_ data: Data, maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, // (decoded here, not on the main thread when first drawn)
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// a picture from the network, filling its frame (the caller sets the frame and clips); the page's surface until it is in
struct RemoteImage: View {
    let url: URL?
    let maxPixel: Int
    var fill = true
    @State private var image: UIImage?
    @State private var shownURL: URL?

    init(url: URL?, maxPixel: Int, fill: Bool = true) {
        self.url = url
        self.maxPixel = maxPixel
        self.fill = fill
        let hit = url.flatMap { ImagePipeline.shared.cached($0, maxPixel: maxPixel) }
        _image = State(initialValue: hit)
        _shownURL = State(initialValue: hit == nil ? nil : url)
    }

    var body: some View {
        Color.clear
            .overlay(picture)
            .task(id: url) {
                guard let url else { image = nil; shownURL = nil; return }
                if shownURL == url, image != nil { return }
                if let hit = ImagePipeline.shared.cached(url, maxPixel: maxPixel) { image = hit; shownURL = url; return }
                let img = await ImagePipeline.shared.image(url, maxPixel: maxPixel)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { image = img; shownURL = url }
            }
    }

    @ViewBuilder private var picture: some View {
        if let image {
            if fill {
                Image(uiImage: image).resizable().interpolation(.medium).scaledToFill().transition(.opacity)
            } else {
                Image(uiImage: image).resizable().interpolation(.medium).scaledToFit().transition(.opacity)
            }
        }
    }
}
