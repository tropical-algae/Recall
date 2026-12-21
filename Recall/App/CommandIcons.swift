import AppKit

@MainActor
private let iconCache: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.countLimit = 48
    cache.totalCostLimit = 2 * 1024 * 1024
    return cache
}()

@MainActor
func forgetCustomIcon(_ id: UUID) {
    iconCache.removeObject(forKey: id.uuidString as NSString)
}

@MainActor
func applicationIcon(for command: Command, store: CommandIconStore = .shared) -> NSImage {
    if let id = command.customIconID {
        let key = id.uuidString as NSString
        if let cached = iconCache.object(forKey: key) { return cached }
        if let image = store.read(id: id)?.image {
            return cacheThumbnail(NSImage(cgImage: image, size: NSSize(width: 48, height: 48)), key: key)
        }
    }
    guard case let .openApplication(identifier, path) = command.action else {
        if let app = command.action.applicationURL { return NSWorkspace.shared.icon(forFile: app.path) }
        let symbol: String
        if case .runShortcut = command.action { symbol = "square.stack.3d.up" } else { symbol = "link" }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: command.action.targetLabel) ?? NSImage()
    }
    let key = (identifier + "|" + path) as NSString
    if let cached = iconCache.object(forKey: key) { return cached }
    guard let url = command.action.applicationURL else {
        return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: "应用不可用") ?? NSImage()
    }
    // Launch Services may not be ready yet when the menu extra starts.
    let image: NSImage
    if NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) == nil,
       let bundle = Bundle(url: url),
       let file = bundle.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
       let icon = bundle.url(forResource: (file as NSString).deletingPathExtension, withExtension: "icns"),
       let bitmap = NSImage(contentsOf: icon) {
        image = bitmap
    } else {
        image = NSWorkspace.shared.icon(forFile: url.path)
    }
    return cacheThumbnail(image, key: key)
}

@MainActor
private func cacheThumbnail(_ image: NSImage, key: NSString) -> NSImage {
    // The largest icon is 48 pt. Keep only a Retina tile, not the original
    // multi-resolution NSImage and its potentially 1024 px representations.
    let side = 96
    guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    context.interpolationQuality = .high
    image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
    NSGraphicsContext.restoreGraphicsState()
    guard let pixels = context.makeImage() else { return image }
    let tile = NSImage(cgImage: pixels, size: NSSize(width: 48, height: 48))
    iconCache.setObject(tile, forKey: key, cost: pixels.bytesPerRow * pixels.height)
    return tile
}
