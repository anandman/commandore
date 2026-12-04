import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import FleetBridgeCore

enum PhonePalette {
    #if os(macOS)
    static let paper = Color(nsColor: .windowBackgroundColor)
    #else
    static let paper = Color(uiColor: .systemBackground)
    static let grouped = Color(uiColor: .systemGroupedBackground)
    #endif
    static let secondary = Color.secondary
    static let purple = adaptive(light: 0x6542C5, dark: 0xBF9AFF)
    static let attention = adaptive(light: 0x994900, dark: 0xFFB359)
    static let blocked = adaptive(light: 0xB3212D, dark: 0xFF747A)
    static let working = adaptive(light: 0x216D36, dark: 0x8BDC89)
    static let monitoring = adaptive(light: 0x185DA8, dark: 0x78BBFF)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
        #else
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
        #endif
    }
}
private final class PhoneProviderResourceBundle: NSObject {}
#if !os(macOS)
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
#endif

struct PhoneProviderMark:View {
    let provider:String
    #if !os(macOS)
    @Environment(\.colorScheme) private var colorScheme
    #endif
    var body:some View {
        Group {
            #if os(macOS)
            if let art = AgentProvider(rawValue: provider) {
                Image("Phone" + (art == .opencode ? "OpenCode" : art.rawValue.capitalized), bundle: Bundle(for: PhoneProviderResourceBundle.self))
                    .resizable().scaledToFit()
            } else {
                Image(systemName: "terminal").resizable().scaledToFit()
            }
            #else
            if let image=PhoneProviderArtwork.image(for:provider,dark:colorScheme == .dark) {
                Image(uiImage:image).resizable().scaledToFit()
            } else {
                Image(systemName:AgentProvider(rawValue:provider)?.symbol ?? "terminal").resizable().scaledToFit()
            }
            #endif
        }.accessibilityLabel(AgentProvider.title(for:provider))
    }
}
struct PhoneRainbowMark:View {
    #if !os(macOS)
    private static let mark=UIImage(named:"CommandoreMark",in:Bundle(for:PhoneProviderResourceBundle.self),compatibleWith:nil)
    #endif
    var body:some View {
        Group {
            #if os(macOS)
            Image("CommandoreMark", bundle: Bundle(for: PhoneProviderResourceBundle.self)).resizable().scaledToFit()
            #else
            if let mark=Self.mark {Image(uiImage:mark).resizable().scaledToFit()}
            else {Image(systemName:"desktopcomputer").resizable().scaledToFit()}
            #endif
        }.accessibilityHidden(true)
    }
}

struct PhoneSessionButtonStyle:ButtonStyle {
    func makeBody(configuration:Configuration)->some View {
        configuration.label.background(configuration.isPressed ? PhonePalette.purple.opacity(0.12) : .clear).contentShape(Rectangle())
    }
}
