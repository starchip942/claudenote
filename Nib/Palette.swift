import SwiftUI
import UIKit

/// Paper is white, the desk is a cool grey, and there is one accent: blue ink.
/// Orange belongs to Claude, so you can always tell whose writing is whose.
enum Palette {
    static let deskUI = dynamic("#E3E7EA", "#15181C")
    static let surfaceUI = dynamic("#FFFFFF", "#24292F")
    static let desk = Color(uiColor: deskUI)
    static let surface = Color(uiColor: surfaceUI)
    static let well = Color(uiColor: dynamic("#EEF1F3", "#30363D"))
    static let ink = Color(uiColor: dynamic("#18222D", "#EDF1F4"))
    static let quietUI = dynamic("#5F6C78", "#9AA7B3")
    static let quiet = Color(uiColor: quietUI)
    static let line = Color(uiColor: dynamic("#D3D9DE", "#3A424A"))
    static let accentUI = dynamic("#2747B0", "#8FA8FF")
    static let accent = Color(uiColor: accentUI)
    static let claudeUI = UIColor(hex: "#C2500F")
    static let claude = Color(uiColor: dynamic("#DD6414", "#FF9A52"))

    static func dynamic(_ light: String, _ dark: String) -> UIColor {
        let l = UIColor(hex: light), d = UIColor(hex: dark)
        return UIColor { $0.userInterfaceStyle == .dark ? d : l }
    }
}

extension UIColor {
    convenience init(hex: String) {
        var v: UInt64 = 0
        Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&v)
        self.init(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    var hex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> Int { Int((min(1, max(0, v)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}
