import ImageIO
import SwiftUI

extension FocusMood {
    var title: String {
        switch self {
        case .distracted: tr("分心", "Distracted")
        case .neutral: tr("一般", "Neutral")
        case .focused: tr("专注", "Focused")
        }
    }
}

struct MoodFace: View {
    let mood: FocusMood
    var play: Int = 0

    @Environment(\.tomaMotion) private var motion
    @State private var lastPlay = 0
    @State private var frame: CGImage?

    private struct Request: Equatable {
        let mood: FocusMood
        let play: Int
        let reduced: Bool
    }

    var body: some View {
        let request = Request(mood: mood, play: play, reduced: motion.reduced)
        let current = play > 0 && !motion.reduced ? frame : nil
        if let image = current ?? FaceArt.poster(for: mood) {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
                .transaction { $0.animation = nil }
                .task(id: request) { await animate(request) }
        }
    }

    private func animate(_ request: Request) async {
        guard !Task.isCancelled else { return }
        let triggered = request.play > lastPlay
        lastPlay = request.play
        frame = nil
        guard triggered, !request.reduced else { return }
        #if DEBUG
        if isStaticUITest { return }
        #endif
        guard let clip = await FaceArt.shared.clip(for: request.mood) else { return }

        // Absolute deadlines keep a delayed update from stretching the whole reaction.
        var deadline = ContinuousClock.now
        for image in clip.images {
            guard !Task.isCancelled else { return }
            frame = image
            deadline += clip.interval
            do {
                try await Task.sleep(until: deadline, clock: .continuous)
            } catch {
                return
            }
        }
        frame = nil
    }
}

private actor FaceArt {
    static let shared = FaceArt()

    final class Clip: Sendable {
        let images: [CGImage]
        let interval: Duration

        init(images: [CGImage], interval: Duration) {
            self.images = images
            self.interval = interval
        }
    }

    // History needs only three stills. The larger, evictable clips are decoded
    // off the main actor only when a reaction is requested.
    @MainActor private static var posters: [FocusMood: CGImage] = [:]
    private let clips = NSCache<NSString, Clip>()

    private static func source(for mood: FocusMood) -> CGImageSource? {
        guard let url = Bundle.main.url(forResource: "TomaFace-\(mood.rawValue)", withExtension: "apng")
        else { return nil }
        return CGImageSourceCreateWithURL(url as CFURL, nil)
    }

    @MainActor static func poster(for mood: FocusMood) -> CGImage? {
        if let image = posters[mood] { return image }
        guard let source = source(for: mood) else { return nil }
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        posters[mood] = image
        return image
    }

    func clip(for mood: FocusMood) -> Clip? {
        let key = mood.rawValue as NSString
        if let cached = clips.object(forKey: key) { return cached }
        guard let source = Self.source(for: mood) else { return nil }
        // Each APNG uses a constant frame rate. The clamped ImageIO delay would
        // slow all three animations to 20 fps.
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any],
              let interval = png[kCGImagePropertyAPNGUnclampedDelayTime] as? Double,
              interval > 0 else { return nil }

        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        var images: [CGImage] = []
        for index in 0..<CGImageSourceGetCount(source) {
            guard !Task.isCancelled,
                  let image = CGImageSourceCreateImageAtIndex(source, index, options) else { return nil }
            images.append(image)
        }
        let clip = Clip(images: images, interval: .seconds(interval))
        clips.setObject(clip, forKey: key)
        return clip
    }
}
