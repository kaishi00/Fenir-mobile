import Foundation

/// The color of a bot's place, and whether dark or light words read better on it.
struct BotColor: Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    /// Dark words, unless light ones have more contrast.
    var takesDarkWords: Bool {
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        let light = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        return (light + 0.05) / 0.0533 > 1.05 / (light + 0.05)
    }

    static let gray = BotColor(red: 0xC3 / 255, green: 0xCB / 255, blue: 0xE0 / 255)

    /// The strongest color of a picture, made light enough for dark words.
    /// `rgba` holds four bytes for each pixel.
    init(strongestIn rgba: [UInt8]) {
        struct Hue { var weight = 0.0, hue = 0.0, strength = 0.0 }
        var hues = [Hue](repeating: Hue(), count: 18)
        for i in stride(from: 0, to: rgba.count - 3, by: 4) where rgba[i + 3] >= 128 {
            let r = Double(rgba[i]) / 255, g = Double(rgba[i + 1]) / 255, b = Double(rgba[i + 2]) / 255
            let most = max(r, g, b), spread = most - min(r, g, b)
            if spread < 0.08 { continue }
            let sixth = most == r ? (g - b) / spread + 6 : most == g ? (b - r) / spread + 2 : (r - g) / spread + 4
            let hue = sixth.truncatingRemainder(dividingBy: 6) * 60
            let weight = spread * spread * (0.3 + most)
            let at = Int(hue / 20) % 18
            hues[at].weight += weight
            hues[at].hue += weight * hue
            hues[at].strength += weight * spread / most
        }
        guard let top = hues.max(by: { $0.weight < $1.weight }), top.weight >= 4 else {
            self = .gray
            return
        }
        self.init(hue: top.hue / top.weight, saturation: min(0.86, max(0.42, top.strength / top.weight)), lightness: 0.72)
    }

    init(hue: Double, saturation: Double, lightness: Double) {
        func part(_ n: Double) -> Double {
            let k = (n + hue / 30).truncatingRemainder(dividingBy: 12)
            return lightness - saturation * min(lightness, 1 - lightness) * max(-1, min(k - 3, 9 - k, 1))
        }
        self.init(red: part(0), green: part(8), blue: part(4))
    }

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}
