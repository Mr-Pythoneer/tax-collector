import AppKit

/// The app's look. Kept out of the screens' library: whoever hosts the screens decides how they look.
enum Appearance {
    /// Light by default (dark text on white is easier to read), or Dark, or whatever the Mac uses.
    /// "paper" and "ink" are the names older versions saved.
    static func apply(_ appearance: String) {
        switch appearance {
        case "dark", "ink": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "system": NSApp.appearance = nil
        default: NSApp.appearance = NSAppearance(named: .aqua)
        }
    }
}
