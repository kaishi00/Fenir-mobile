import ImageIO
import SwiftUI
import ImageIO
import UIKit

/// Fenir's colors, dark and light, named once.
enum Look {
    static let page = color(0x080B14, 0xF3F5FC)
    static let raised = color(0x111728, 0xE6EAF7)
    static let raisedMore = color(0x1A2239, 0xD8DEF1)
    static let edge = color(0x323C60, 0xBCC5DF)
    static let ink = color(0xEEF2FF, 0x0B1121)
    static let quiet = color(0x9AA5C6, 0x515C7B)
    /// Your turn, or something to tap.
    static let turn = color(0xAA9CFE, 0x5A3FD0)
    /// Fenir is working.
    static let working = color(0x6DCFFE, 0x07668A)
    static let iris = color(0x9982FF, 0x9982FF)
    static let ice = color(0x55CAFF, 0x55CAFF)
    /// In a chart: what a model read, and the part of it that it had before.
    static let read = color(0x55CAFF, 0x07668A)
    static let readBefore = color(0x2F7396, 0x3E93BA)
    /// Something is broken, and nothing else.
    static let broken = color(0xFFB454, 0x8F5200)
    static let glass = color(0x141B30, 0xFFFFFF)
    static let dark = UIColor(hex: 0x080B14)
    /// The two strokes of Fenir's logo, which are the same in the dark and in the light.
    static let upperStroke = [0x6C69FA, 0x9982FF, 0xC3ACFF].map { Color(uiColor: UIColor(hex: UInt32($0))) }
    static let lowerStroke = [0x4289FA, 0x55CAFF, 0x8CF0FF].map { Color(uiColor: UIColor(hex: UInt32($0))) }

    private static func color(_ dark: UInt32, _ light: UInt32) -> UIColor {
        let dark = UIColor(hex: dark), light = UIColor(hex: light)
        return UIColor { $0.userInterfaceStyle == .light ? light : dark }
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

extension Color {
    static let page = Color(uiColor: Look.page)
    static let raised = Color(uiColor: Look.raised)
    static let raisedMore = Color(uiColor: Look.raisedMore)
    static let edge = Color(uiColor: Look.edge)
    static let ink = Color(uiColor: Look.ink)
    static let quiet = Color(uiColor: Look.quiet)
    static let turn = Color(uiColor: Look.turn)
    static let working = Color(uiColor: Look.working)
    static let broken = Color(uiColor: Look.broken)
}

extension BotColor {
    var ui: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }
    var uiWords: UIColor { takesDarkWords ? Look.dark : .white }
    var color: Color { Color(uiColor: ui) }
    var words: Color { Color(uiColor: uiWords) }
}

extension UIImage {
    /// Made small and decoded behind what the person does, so that nothing waits when it is drawn. Nil for what can't be read.
    nonisolated static func small(_ data: Data, longest: Int) async -> UIImage? {
        let how: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: longest]
        return CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, how as CFDictionary) }.map { UIImage(cgImage: $0) }
    }

    /// The color a picture gives its bot's place.
    var strongestColor: BotColor? {
        guard let cgImage else { return nil }
        let side = 32
        var rgba = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return drawn ? BotColor(strongestIn: rgba) : nil
    }
}

/// Red Hat in the sizes of the design. All of it grows with the text size the person chose.
enum Lettering {
    enum Face: String {
        case display = "RedHatDisplay-SemiBold", displayMedium = "RedHatDisplay-Medium"
        case text = "RedHatText-Regular", medium = "RedHatText-Medium", strong = "RedHatText-SemiBold"
        case mono = "RedHatMono-Regular"
    }

    static func ui(_ face: Face, _ size: CGFloat, for traits: UITraitCollection? = nil) -> UIFont {
        let font = UIFont(name: face.rawValue, size: size) ?? .systemFont(ofSize: size)
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: font, compatibleWith: traits)
    }
}

extension Font {
    static func fenir(_ face: Lettering.Face, _ size: CGFloat) -> Font {
        .custom(face.rawValue, size: size, relativeTo: .body)
    }
}

/// Fenir's cut corner: two opposite corners round, the other two nearly square.
struct Cut: Shape {
    var round: CGFloat = 0.42
    var sharp: CGFloat = 0.09

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        return UnevenRoundedRectangle(topLeadingRadius: side * round, bottomLeadingRadius: side * sharp, bottomTrailingRadius: side * round, topTrailingRadius: side * sharp).path(in: rect)
    }
}

/// The same for what is wide, such as the main button of a page.
extension Shape where Self == UnevenRoundedRectangle {
    static var mainButton: UnevenRoundedRectangle { .init(topLeadingRadius: 20, bottomLeadingRadius: 7, bottomTrailingRadius: 20, topTrailingRadius: 7) }
}

extension Look {
    /// What iOS draws itself is written like the rest.
    @MainActor static func letterSystemParts() {
        UINavigationBar.appearance().titleTextAttributes = [.font: Lettering.ui(.strong, 17)]
        UISegmentedControl.appearance().setTitleTextAttributes([.font: Lettering.ui(.medium, 14)], for: .normal)
        UISegmentedControl.appearance().setTitleTextAttributes([.font: Lettering.ui(.strong, 14)], for: .selected)
    }
}

extension UIView {
    /// Which way things go: 1 to the right, and -1 where people read from there. SwiftUI turns around by itself, what is moved by hand doesn't.
    var way: CGFloat { effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1 }
}

extension String {
    /// Whether its first letter is one that is read from the right, as in Arabic and Hebrew.
    var startsAtTheRight: Bool {
        guard let first = unicodeScalars.first(where: \.properties.isAlphabetic)?.value else { return false }
        return (0x0590...0x08FF).contains(first) || (0xFB1D...0xFDFF).contains(first) || (0xFE70...0xFEFF).contains(first) || (0x10800...0x10FFF).contains(first) || (0x1E800...0x1EFFF).contains(first)
    }
}

/// How things move. The numbers are from the prototype's notes, "Movement in numbers".
enum Motion {
    static let normal = Animation.timingCurve(0.2, 0.8, 0.25, 1, duration: 0.3)
    static let quick = Animation.timingCurve(0.2, 0.8, 0.25, 1, duration: 0.2)
    static let panel = Animation.spring(duration: 0.34, bounce: 0)
    static let bounce = Animation.spring(duration: 0.4, bounce: 0.35)

    @MainActor static var isCalm: Bool { UIAccessibility.isReduceMotionEnabled }

    /// With reduced motion things are simply in their new place.
    @MainActor static func with(_ animation: Animation, _ change: () -> Void) {
        withAnimation(isCalm ? nil : animation, change)
    }

    @MainActor static func animate(_ duration: TimeInterval, delay: TimeInterval = 0, bounce: CGFloat = 0, _ change: @escaping () -> Void, done: (() -> Void)? = nil) {
        if isCalm {
            change()
            done?()
            return
        }
        UIView.animate(springDuration: duration, bounce: bounce, delay: delay, options: [.allowUserInteraction], animations: change) { _ in done?() }
    }
}

/// A button gives in a little while it is pressed.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}
