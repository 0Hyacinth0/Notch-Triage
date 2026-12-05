import AppKit

enum CompanionPose: String {
    case idle, stretch, wave
}

@MainActor enum CompanionArtwork {
    private static var cache: [String: NSImage] = [:]

    static func sprite(family: Int, form: Int, pose: CompanionPose = .idle) -> NSImage {
        let key = "\(family)-\(form)-\(pose.rawValue)"
        if let cached = cache[key] { return cached }
        let image = CompanionSpriteAtlas.sprite(family: family, form: form, pose: pose)
            ?? NSImage(systemSymbolName: "pawprint.fill", accessibilityDescription: nil)
            ?? NSImage(size: NSSize(width: 128, height: 128))
        cache[key] = image
        return image
    }
}
