import SwiftUI
import AppKit

/// App typeface: PKRacha (bundled in Focal.app/Contents/Resources/Fonts, registered via ATSApplicationFontsPath).
/// Falls back to the system font automatically if the font is missing. Code stays monospaced.
enum Typo {
    static let regular = "PKRacha-Regular"
    static let bold = "PKRacha-Bold"

    static func name(for weight: Font.Weight) -> String {
        [.semibold, .bold, .heavy, .black].contains(weight) ? bold : regular
    }

    static let sizes: [Font.TextStyle: CGFloat] = [
        .largeTitle: 26, .title: 22, .title2: 17, .title3: 15, .headline: 13, .body: 13,
        .callout: 12, .subheadline: 11, .footnote: 10, .caption: 10, .caption2: 10,
    ]
}

extension Font {
    static func racha(_ size: CGFloat, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(Typo.name(for: weight), size: size, relativeTo: style)
    }

    static func racha(_ style: Font.TextStyle, _ weight: Font.Weight = .regular) -> Font {
        racha(Typo.sizes[style] ?? 13, style == .headline && weight == .regular ? .bold : weight, relativeTo: style)
    }
}
