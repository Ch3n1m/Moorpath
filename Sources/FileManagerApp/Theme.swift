import SwiftUI
import AppKit

enum Palette {
    static let canvas = adaptive(light:0xFDFDFC,dark:0x1B201E)
    static let sidebar = adaptive(light:0xF4F5F1,dark:0x222925)
    static let toolbar = adaptive(light:0xFAFBF8,dark:0x202622)
    static let accent = adaptive(light:0x557564,dark:0xA4C9B3)
    static let selection = adaptive(light:0xE6EEE7,dark:0x334B3E)
    static let secondary = adaptive(light:0x737C75,dark:0xA6B3AA)
    static let folder = adaptive(light:0x8B9972,dark:0xB5C797)
    static let line = adaptive(light:0xE8ECE6,dark:0x343E37)
    private static func adaptive(light:UInt32,dark:UInt32) -> Color {
        Color(nsColor:NSColor(name:nil) { appearance in
            let value = appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed:CGFloat((value>>16)&255)/255,green:CGFloat((value>>8)&255)/255,
                           blue:CGFloat(value&255)/255,alpha:1)
        })
    }
}
