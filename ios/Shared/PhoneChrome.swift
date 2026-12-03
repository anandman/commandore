import SwiftUI
import UIKit
import FleetBridgeCore

enum PhonePalette {
    static let paper = Color(uiColor: .systemBackground)
    static let grouped = Color(uiColor: .systemGroupedBackground)
    static let secondary = Color.secondary
    static let purple = adaptive(light: 0x6542C5, dark: 0xBF9AFF)
    static let attention = adaptive(light: 0x994900, dark: 0xFFB359)
    static let blocked = adaptive(light: 0xB3212D, dark: 0xFF747A)
    static let working = adaptive(light: 0x216D36, dark: 0x8BDC89)
    static let monitoring = adaptive(light: 0x185DA8, dark: 0x78BBFF)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
}
private final class PhoneProviderResourceBundle: NSObject {}
enum PhoneProviderArtwork {
    // WidgetKit budgets the source raster, even when SwiftUI displays it at 22 pt.
    // Keep the desktop artwork and cache a thumbnail sharp enough for a 3× display.
    private static let bundle=Bundle(for:PhoneProviderResourceBundle.self)
    private static let codex=UIImage(named:"PhoneCodex",in:bundle,compatibleWith:nil).flatMap(thumbnail)
    private static let claude=UIImage(named:"PhoneClaude",in:bundle,compatibleWith:nil).flatMap(thumbnail)
    private static let antigravity=UIImage(named:"PhoneAntigravity",in:bundle,compatibleWith:nil).flatMap(thumbnail)
    private static let opencode=UIImage(named:"PhoneOpenCode",in:bundle,compatibleWith:UITraitCollection(userInterfaceStyle:.light)).flatMap(thumbnail)
    private static let opencodeDark=UIImage(named:"PhoneOpenCode",in:bundle,compatibleWith:UITraitCollection(userInterfaceStyle:.dark)).flatMap(thumbnail)
    static func thumbnail(_ image:UIImage)->UIImage? {
        image.preparingThumbnail(of:CGSize(width:66,height:66))
    }
    static func image(for provider:String,dark:Bool=false)->UIImage? {
        switch AgentProvider(rawValue:provider) {
        case .codex:return codex
        case .claude:return claude
        case .antigravity:return antigravity
        case .opencode:return dark ? opencodeDark : opencode
        case nil:return nil
        }
    }
}
struct PhoneProviderMark:View {
    let provider:String
    @Environment(\.colorScheme) private var colorScheme
    var body:some View {
        Group {
            if let image=PhoneProviderArtwork.image(for:provider,dark:colorScheme == .dark) {
                Image(uiImage:image).resizable().scaledToFit()
            } else {
                Image(systemName:AgentProvider(rawValue:provider)?.symbol ?? "terminal").resizable().scaledToFit()
            }
        }.accessibilityLabel(AgentProvider.title(for:provider))
    }
}
struct PhoneRainbowMark:View {
    private static let mark=UIImage(named:"CommandoreMark",in:Bundle(for:PhoneProviderResourceBundle.self),compatibleWith:nil)
    var body:some View {
        Group {
            if let mark=Self.mark {Image(uiImage:mark).resizable().scaledToFit()}
            else {Image(systemName:"desktopcomputer").resizable().scaledToFit()}
        }.accessibilityHidden(true)
    }
}

struct PhoneSessionButtonStyle:ButtonStyle {
    func makeBody(configuration:Configuration)->some View {
        configuration.label.background(configuration.isPressed ? PhonePalette.purple.opacity(0.12) : .clear).contentShape(Rectangle())
    }
}
