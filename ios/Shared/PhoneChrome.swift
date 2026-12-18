import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import FleetBridgeCore

enum PhonePalette {
    static let canvas = adaptive(light: 0xF0EEE8, dark: 0x17161C)
    static let paper = adaptive(light: 0xFFFEFA, dark: 0x211F28)
    static let control = adaptive(light: 0xF2EFEA, dark: 0x302C38)
    static let rule = adaptive(light: 0xDEDAD1, dark: 0x413C49)
    static let secondary = adaptive(light: 0x665F68, dark: 0xBDB5C4)
    static let purple = adaptive(light: 0x59399C, dark: 0xCEB5F4)
    static let attention = adaptive(light: 0x994900, dark: 0xFFB359)
    static let blocked = adaptive(light: 0xB3212D, dark: 0xFF747A)
    static let working = adaptive(light: 0x216D36, dark: 0x8BDC89)
    static let monitoring = adaptive(light: 0x185DA8, dark: 0x78BBFF)
    static let rainbow = [
        adaptive(light: 0xC95757, dark: 0xE07779),
        adaptive(light: 0xCF8046, dark: 0xE89B62),
        adaptive(light: 0xC7A044, dark: 0xE4BD68),
        adaptive(light: 0x61916B, dark: 0x87B593),
        adaptive(light: 0x557FA5, dark: 0x82A8CF),
        adaptive(light: 0x80619C, dark: 0xAC90C4)
    ]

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
    private static let pi=UIImage(named:"PhonePi",in:bundle,compatibleWith:nil).flatMap(thumbnail)
    private static let opencode=UIImage(named:"PhoneOpenCode",in:bundle,compatibleWith:UITraitCollection(userInterfaceStyle:.light)).flatMap(thumbnail)
    private static let opencodeDark=UIImage(named:"PhoneOpenCode",in:bundle,compatibleWith:UITraitCollection(userInterfaceStyle:.dark)).flatMap(thumbnail)
    static func thumbnail(_ image:UIImage)->UIImage? {
        image.preparingThumbnail(of:CGSize(width:66,height:66))
    }
    static func image(for provider:String,dark:Bool=false)->UIImage? {
        if provider == "pi" { return pi }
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
    static func title(for provider: String) -> String {
        provider == "pi" ? "Pi" : AgentProvider.title(for: provider)
    }
    #if !os(macOS)
    @Environment(\.colorScheme) private var colorScheme
    #endif
    var body:some View {
        Group {
            #if os(macOS)
            if provider == "pi" {
                Image("PhonePi", bundle: Bundle(for: PhoneProviderResourceBundle.self)).resizable().scaledToFit()
            } else if let art = AgentProvider(rawValue: provider) {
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
        }.accessibilityLabel(Self.title(for: provider))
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

struct CommandoreToolbar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: 940)
                .frame(maxWidth: .infinity)
            Rectangle()
                .fill(PhonePalette.rule)
                .frame(height: 1)
                .overlay(alignment: .leading) {
                    HStack(spacing: 0) {
                        ForEach(PhonePalette.rainbow.indices, id: \.self) { index in
                            Rectangle().fill(PhonePalette.rainbow[index])
                        }
                    }
                    .frame(width: 60, height: 2)
                    .padding(.leading, 16)
                }
                .accessibilityHidden(true)
        }
        .background(PhonePalette.paper)
    }
}

struct CommandoreToolbarLabel: View {
    let symbol: String
    var title: String? = nil
    var menu = false
    var foreground: Color = .primary

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.subheadline.weight(.medium))
            if let title { Text(title).font(.subheadline.weight(.medium)).lineLimit(1) }
            if menu { Image(systemName: "chevron.down").font(.caption2.weight(.semibold)) }
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, title == nil ? 0 : 9)
        .frame(minWidth: 30, minHeight: 30)
        .commandoreControlPlate()
        #if os(iOS)
        .frame(minWidth: 44, minHeight: 44)
        #endif
        .contentShape(Rectangle())
    }
}

extension View {
    func commandoreControlPlate() -> some View {
        background(PhonePalette.control, in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7).strokeBorder(PhonePalette.rule, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

struct PhoneSessionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? PhonePalette.purple.opacity(0.12) : .clear)
            .contentShape(Rectangle())
    }
}
