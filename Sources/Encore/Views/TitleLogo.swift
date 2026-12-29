import SwiftUI

/// The show's or film's logo at the top of the player, or its name while the logo loads,
/// when there isn't one, and when the logo wouldn't show up against a darkened picture.
struct PlayerTitle: View {
    let name: String
    let logo: String?
    var nameSize: CGFloat

    @State private var picture: CGImage?

    init(name: String, logo: String?, nameSize: CGFloat) {
        self.name = name
        self.logo = logo
        self.nameSize = nameSize
        _picture = State(initialValue: logo.flatMap { TitleLogo.ready[$0] })
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let picture {
                let size = TitleLogo.size(width: picture.width, height: picture.height)
                Image(decorative: picture, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)
                    .padding(.bottom, 4)
                    .accessibilityLabel(name)
                    .transition(.opacity)
            } else {
                Text(name).font(.system(size: nameSize, weight: .bold)).transition(.opacity)
            }
        }
        .task(id: logo) {
            let made = await TitleLogo.picture(logo)
            guard !Task.isCancelled, made !== picture else { return }
            withAnimation(.easeOut(duration: 0.2)) { picture = made }
        }
    }
}

/// Makes logos fit to stand in for a name: they come in every shape, often with empty
/// margins, sometimes black, and now and then as a picture with a solid background.
enum TitleLogo {
    /// The ones made this launch, so switching between window and full screen shows the
    /// logo at once.
    @MainActor static var ready: [String: CGImage] = [:]

    /// nil: show the name.
    @MainActor static func picture(_ logo: String?) async -> CGImage? {
        guard let logo, let url = URL(string: logo) else { return nil }
        if let made = ready[logo] { return made }
        // The size the loading screen and the title's page use, so it's usually here already.
        guard let image = await ImagePipeline.shared.image(url, maxPixel: 900),
              let whole = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let made = await Task.detached(priority: .userInitiated) { usable(whole) }.value
        if let made { ready[logo] = made }
        return made
    }

    /// Every logo gets about the same area, so a wide one isn't tiny beside a square one,
    /// within a box that keeps clear of the picture.
    static func size(width: Int, height: Int) -> CGSize {
        guard width > 0, height > 0 else { return .zero }
        let area = 12_000.0, widest = 300.0, tallest = 72.0
        let shape = Double(width) / Double(height)
        let h = min((area / shape).squareRoot(), tallest, widest / shape)
        return CGSize(width: h * shape, height: h)
    }

    /// The logo without its empty margins; nil when it's too dark to read over video or has
    /// a solid background.
    static func usable(_ image: CGImage) -> CGImage? {
        // A small copy is enough to judge by.
        let by = max(1, Double(max(image.width, image.height)) / 300)
        let w = max(1, Int(Double(image.width) / by)), h = max(1, Int(Double(image.height) / by))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = px.withUnsafeMutableBytes { buffer -> Bool in
            guard let c = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                    space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }

        var left = w, right = -1, top = h, bottom = -1
        var solid = 0, visible = 0.0, bright = 0.0
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * w + x) * 4
                let a = Double(px[i + 3]) / 255
                guard a > 0.1 else { continue }
                left = min(left, x); right = max(right, x)
                top = min(top, y); bottom = max(bottom, y)
                if a > 0.95 { solid += 1 }
                visible += a
                let r = Double(px[i]) / 255 / a, g = Double(px[i + 1]) / 255 / a, b = Double(px[i + 2]) / 255 / a
                // Halfway between the strongest color and perceived brightness: a strong
                // red reads well over video, a navy doesn't.
                if (max(r, g, b) + 0.2126 * r + 0.7152 * g + 0.0722 * b) / 2 > 0.4 { bright += a }
            }
        }
        guard right >= left, bottom >= top else { return nil }
        let box = (right - left + 1) * (bottom - top + 1)
        guard Double(solid) < 0.97 * Double(box), bright > 0.25 * visible else { return nil }

        let sx = Double(image.width) / Double(w), sy = Double(image.height) / Double(h)
        let kept = CGRect(x: Double(left) * sx, y: Double(top) * sy,
                          width: Double(right - left + 1) * sx, height: Double(bottom - top + 1) * sy)
        return image.cropping(to: kept.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height)))
    }
}
