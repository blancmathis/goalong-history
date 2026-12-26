#if os(macOS)
import AppKit
import SwiftUI

/// The logo of a well-known site, from the app itself: nothing is asked to the network.
enum SiteLogos {
    /// « www.youtube.com » and « m.youtube.com » are YouTube; « notyoutube.com » is not.
    static func name(for host: String) -> String? {
        var labels = SharingSubjectKey.normalizedHost(host).split(separator: ".")
        while labels.count > 1 {
            if let name = SiteLogoAssets.domains[labels.joined(separator: ".")] { return name }
            labels.removeFirst()
        }
        return nil
    }

    static func image(for host: String) -> NSImage? { name(for: host).flatMap(image(named:)) }

    static func image(named name: String) -> NSImage? {
        if let known = cache.object(forKey: name as NSString) { return known }
        guard let text = SiteLogoAssets.images[name], let data = Data(base64Encoded: text), let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: name as NSString)
        return image
    }

    private static let cache = NSCache<NSString, NSImage>()
}

/// A site or an app without a picture: its letter, as the mock-up draws it.
struct SiteLetterTile: View {
    let letter: String
    let size: CGFloat

    var body: some View {
        Text(letter).font(.system(size: max(size * 0.56, min(size, WebsiteIconView.minimumLetterSize)), weight: .semibold))
            .foregroundStyle(HomeTheme.soft).frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(HomeTheme.chip))
    }
}

/// A logo as the mock-up draws it: a rounded square with a thin line inside its edge.
struct SiteLogoTile: View {
    let image: NSImage
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            .frame(width: size, height: size).background(HomeTheme.chip).clipShape(shape)
            .overlay(shape.strokeBorder(HomeTheme.ink.opacity(0.11), lineWidth: size < 14 ? 0.5 : 1))
    }
}
#endif
