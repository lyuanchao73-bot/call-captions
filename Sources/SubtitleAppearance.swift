import Foundation
import SwiftUI
import UIKit

enum SubtitleTextColor: String, CaseIterable, Identifiable {
    case white
    case warmYellow
    case mintGreen
    case skyBlue
    case black

    var id: String { rawValue }

    var label: String {
        switch self {
        case .white: return "白"
        case .warmYellow: return "浅黄"
        case .mintGreen: return "浅绿"
        case .skyBlue: return "浅蓝"
        case .black: return "黑"
        }
    }

    var uiColor: UIColor {
        switch self {
        case .white:
            return UIColor(white: 0.97, alpha: 1.0)
        case .warmYellow:
            return UIColor(red: 1.0, green: 243.0 / 255.0, blue: 176.0 / 255.0, alpha: 1.0)
        case .mintGreen:
            return UIColor(red: 167.0 / 255.0, green: 243.0 / 255.0, blue: 208.0 / 255.0, alpha: 1.0)
        case .skyBlue:
            return UIColor(red: 186.0 / 255.0, green: 230.0 / 255.0, blue: 1.0, alpha: 1.0)
        case .black:
            return UIColor(red: 22.0 / 255.0, green: 25.0 / 255.0, blue: 32.0 / 255.0, alpha: 1.0)
        }
    }

    var swiftUIColor: Color { Color(uiColor: uiColor) }

    func speakerUIColor(role: String, alpha: CGFloat = 1.0) -> UIColor {
        let isHer = (role == "her" || role == "user")
        if self == .black {
            return isHer
                ? UIColor(red: 180.0 / 255.0, green: 83.0 / 255.0, blue: 9.0 / 255.0, alpha: alpha)
                : UIColor(red: 29.0 / 255.0, green: 78.0 / 255.0, blue: 216.0 / 255.0, alpha: alpha)
        }
        return isHer
            ? UIColor(red: 1.0, green: 208.0 / 255.0, blue: 122.0 / 255.0, alpha: alpha)
            : UIColor(red: 124.0 / 255.0, green: 196.0 / 255.0, blue: 1.0, alpha: alpha)
    }

    func speakerSwiftUIColor(role: String) -> Color {
        Color(uiColor: speakerUIColor(role: role, alpha: 1.0))
    }
}

enum SubtitleBgColor: String, CaseIterable, Identifiable {
    case dark
    case black
    case gray
    case white

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dark: return "深色"
        case .black: return "纯黑"
        case .gray: return "柔和灰"
        case .white: return "白"
        }
    }

    var isLight: Bool { self == .white }

    var baseRGB: (CGFloat, CGFloat, CGFloat) {
        switch self {
        case .dark:
            return (18.0 / 255.0, 21.0 / 255.0, 28.0 / 255.0)
        case .black:
            return (0.0, 0.0, 0.0)
        case .gray:
            return (72.0 / 255.0, 78.0 / 255.0, 92.0 / 255.0)
        case .white:
            return (245.0 / 255.0, 246.0 / 255.0, 248.0 / 255.0)
        }
    }

    var swatchColor: Color {
        let (r, g, b) = baseRGB
        return Color(red: r, green: g, blue: b)
    }

    /// 画中画帧本身不透明，用不透明度将背景色与中性灰混合来表现背景深浅。
    func effectiveUIColor(opacity: Double) -> UIColor {
        let a = CGFloat(min(1.0, max(0.3, opacity)))
        let (r, g, b) = baseRGB
        let backdrop: CGFloat = isLight ? 0.42 : 0.28
        return UIColor(
            red: r * a + backdrop * (1.0 - a),
            green: g * a + backdrop * (1.0 - a),
            blue: b * a + backdrop * (1.0 - a),
            alpha: 1.0
        )
    }
}

enum SubtitleShape: String, CaseIterable, Identifiable {
    case wide
    case square
    case tall

    var id: String { rawValue }

    var label: String {
        switch self {
        case .wide: return "扁条"
        case .square: return "方块"
        case .tall: return "竖长"
        }
    }

    var frameWidth: Int {
        switch self {
        case .wide: return 720
        case .square: return 600
        case .tall: return 480
        }
    }

    var frameHeight: Int {
        switch self {
        case .wide: return 340
        case .square: return 600
        case .tall: return 720
        }
    }

    var aspectRatio: CGFloat {
        CGFloat(frameWidth) / CGFloat(frameHeight)
    }

    var hostSize: CGSize {
        switch self {
        case .wide: return CGSize(width: 180, height: 85)
        case .square: return CGSize(width: 120, height: 120)
        case .tall: return CGSize(width: 96, height: 144)
        }
    }
}

struct SubtitleAppearance: Equatable {
    static let defaultFontSize: Double = 29.0
    static let minFontSize: Double = 18.0
    static let maxFontSize: Double = 44.0
    static let minBgOpacity: Double = 0.3
    static let maxBgOpacity: Double = 1.0

    var fontSize: Double
    var textColor: SubtitleTextColor
    var bgColor: SubtitleBgColor
    var bgOpacity: Double
    var shape: SubtitleShape

    static let `default` = SubtitleAppearance(
        fontSize: defaultFontSize,
        textColor: .white,
        bgColor: .dark,
        bgOpacity: 1.0,
        shape: .wide
    )

    enum Keys {
        static let fontSize = "subtitle.appearance.fontSize"
        static let textColor = "subtitle.appearance.textColor"
        static let bgColor = "subtitle.appearance.bgColor"
        static let bgOpacity = "subtitle.appearance.bgOpacity"
        static let shape = "subtitle.appearance.shape"
    }

    var effectiveBgUIColor: UIColor {
        bgColor.effectiveUIColor(opacity: bgOpacity)
    }

    var effectiveBgSwiftUIColor: Color {
        Color(uiColor: effectiveBgUIColor)
    }

    var dividerUIColor: UIColor {
        bgColor.isLight ? UIColor(white: 0.0, alpha: 0.14) : UIColor(white: 1.0, alpha: 0.12)
    }

    func chromeUIColor(alpha: CGFloat) -> UIColor {
        bgColor.isLight ? UIColor(white: 0.12, alpha: alpha) : UIColor(white: 1.0, alpha: alpha)
    }

    var activeBadgeUIColor: UIColor {
        bgColor.isLight
            ? UIColor(red: 5.0 / 255.0, green: 150.0 / 255.0, blue: 105.0 / 255.0, alpha: 0.95)
            : UIColor(red: 110.0 / 255.0, green: 231.0 / 255.0, blue: 183.0 / 255.0, alpha: 0.92)
    }

    static func load(from defaults: UserDefaults = .standard) -> SubtitleAppearance {
        let rawSize = defaults.object(forKey: Keys.fontSize) as? Double ?? defaultFontSize
        let fontSize = min(maxFontSize, max(minFontSize, rawSize))

        let textColor = (defaults.string(forKey: Keys.textColor).flatMap(SubtitleTextColor.init(rawValue:))) ?? .white
        let bgColor = (defaults.string(forKey: Keys.bgColor).flatMap(SubtitleBgColor.init(rawValue:))) ?? .dark

        let rawOpacity = defaults.object(forKey: Keys.bgOpacity) as? Double ?? 1.0
        let bgOpacity = min(maxBgOpacity, max(minBgOpacity, rawOpacity))

        let shape = (defaults.string(forKey: Keys.shape).flatMap(SubtitleShape.init(rawValue:))) ?? .wide

        return SubtitleAppearance(
            fontSize: fontSize,
            textColor: textColor,
            bgColor: bgColor,
            bgOpacity: bgOpacity,
            shape: shape
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(fontSize, forKey: Keys.fontSize)
        defaults.set(textColor.rawValue, forKey: Keys.textColor)
        defaults.set(bgColor.rawValue, forKey: Keys.bgColor)
        defaults.set(bgOpacity, forKey: Keys.bgOpacity)
        defaults.set(shape.rawValue, forKey: Keys.shape)
    }
}
