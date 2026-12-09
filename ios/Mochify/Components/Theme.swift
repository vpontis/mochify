import UIKit

enum Theme {
    static let accent = UIColor(named: "AccentColor") ?? UIColor.systemBlue

    static let background = UIColor.systemGroupedBackground
    static let cardSurface = UIColor.secondarySystemGroupedBackground
    static let cardBorder = UIColor.separator.withAlphaComponent(0.35)

    static let remembered = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.25, green: 0.80, blue: 0.52, alpha: 1)
            : UIColor(red: 0.11, green: 0.58, blue: 0.35, alpha: 1)
    }

    static let forgotten = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.96, green: 0.42, blue: 0.38, alpha: 1)
            : UIColor(red: 0.82, green: 0.22, blue: 0.20, alpha: 1)
    }

    static let newBadge = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.95, green: 0.72, blue: 0.32, alpha: 1)
            : UIColor(red: 0.76, green: 0.48, blue: 0.08, alpha: 1)
    }

    static let frontFont = UIFont.systemFont(ofSize: 34, weight: .bold)
    static let frontCompactFont = UIFont.systemFont(ofSize: 24, weight: .bold)
    static let backFont = UIFont.systemFont(ofSize: 22, weight: .semibold)
    static let exampleFont = UIFont.systemFont(ofSize: 16, weight: .regular)
    static let translationFont = UIFont.systemFont(ofSize: 14, weight: .regular)
    static let notesFont = UIFont.systemFont(ofSize: 14, weight: .medium)
}
