import UIKit

/// Synfig is an authoring tool only; playback needs no service, account or animation SDK.
@MainActor enum VillageSynfigFrames {
    private static var manifests: [String: VillageAnimationManifest] = [:]
    private static var unavailable = Set<String>()
    private static let sheets: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 12
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()
    private static let frames: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 12
        cache.totalCostLimit = 12 * 1024 * 1024
        return cache
    }()

    private static func url(_ name: String, ext: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Village/motion")
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "motion")
    }

    static func clearImages() { sheets.removeAllObjects(); frames.removeAllObjects() }

    static func poster(character: String) -> UIImage? {
        guard manifest(for: character) != nil else { return nil }
        let key = "\(character)-poster" as NSString
        if let cached = frames.object(forKey: key) { return cached }
        guard let file = url(String(key), ext: "png"),
              let image = UIImage(contentsOfFile: file.path), let bitmap = image.cgImage,
              bitmap.width == 512, bitmap.height == 512 else { return nil }
        frames.setObject(image, forKey: key, cost: bitmap.bytesPerRow * bitmap.height)
        return image
    }

    static func manifest(for character: String) -> VillageAnimationManifest? {
        // Add residents after their own artwork/rig has been visually checked.
        guard supportedCharacters.contains(character), !unavailable.contains(character) else { return nil }
        if let value = manifests[character] { return value }
        guard let source = url(character, ext: "json"),
              let data = try? Data(contentsOf: source), data.count < 65_536,
              let value = try? JSONDecoder().decode(VillageAnimationManifest.self, from: data),
              value.isValid(for: character) else {
            unavailable.insert(character)
            return nil
        }
        manifests[character] = value
        return value
    }

    static let supportedCharacters: Set<String> = ["adam", "atlas", "milo", "noah", "theo", "eva", "luna", "iris", "nova", "saga", "lumi"]

    static func frame(character: String, state: VillagePresence, elapsed: Double, greet: Bool) -> UIImage? {
        guard let manifest = manifest(for: character) else { return nil }
        let name = manifest.clipName(for: state, elapsed: elapsed, greet: greet)
        guard let clip = manifest.clips[name] else { return nil }
        let index = clip.frame(at: elapsed)
        let sheetKey = String(clip.pageName(for: index).dropLast(4)) as NSString
        let localIndex = clip.localFrame(index)
        let frameKey = "\(character)-\(name):\(index)" as NSString
        if let cached = frames.object(forKey: frameKey) { return cached }
        let image: UIImage
        if let cached = sheets.object(forKey: sheetKey) {
            image = cached
        } else {
            guard let file = url(String(sheetKey), ext: "png"),
                  let loaded = UIImage(contentsOfFile: file.path), let bitmap = loaded.cgImage,
                  bitmap.width == manifest.frameWidth * clip.columns,
                  bitmap.height == manifest.frameHeight * ((clip.pageFrameCount + clip.columns - 1) / clip.columns)
            else { return nil }
            image = loaded
            sheets.setObject(image, forKey: sheetKey, cost: bitmap.bytesPerRow * bitmap.height)
        }
        guard let crop = image.cgImage?.cropping(to: CGRect(
            x: (localIndex % clip.columns) * manifest.frameWidth,
            y: (localIndex / clip.columns) * manifest.frameHeight,
            width: manifest.frameWidth, height: manifest.frameHeight)) else { return nil }
        // Materialize the frame so a cropped CGImage does not retain an entire
        // atlas page after it has left the bounded page cache.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let size = CGSize(width: manifest.frameWidth, height: manifest.frameHeight)
        let result = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: crop).draw(in: CGRect(origin: .zero, size: size))
        }
        frames.setObject(result, forKey: frameKey, cost: manifest.frameWidth * manifest.frameHeight * 4)
        return result
    }
}
