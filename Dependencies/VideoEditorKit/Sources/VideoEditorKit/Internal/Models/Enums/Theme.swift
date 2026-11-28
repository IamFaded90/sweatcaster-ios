//
//  Theme.swift
//  VideoEditorKit
//
//  Created by Didi on 24/03/26.
//

import SwiftUI

enum Theme {
    // MARK: - Public Properties

    // FadedAI's blue glass palette; retain adaptive light/dark surfaces.
    static let accent = Color.blue
    static let primary = Color.primary
    static let secondary = Color.secondary
    static let selection = Color(uiColor: .systemBlue)
    static let destructive = Color(uiColor: .systemRed)
    static let outline = Color(uiColor: .separator).opacity(0.35)
    static let sliderTrack = Color(uiColor: .quaternaryLabel).opacity(0.35)
    static let sliderThumb = Color(uiColor: .systemBackground)
    static let rootBackground = LinearGradient(
        colors: [
            Color(uiColor: .systemBackground),
            glassBlue,
            Color(uiColor: .secondarySystemBackground),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let editorBackground = LinearGradient(
        colors: [
            Color(uiColor: .systemBackground),
            glassBlue,
            Color(uiColor: .secondarySystemBackground),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let editorGlow = RadialGradient(
        colors: [
            accent.opacity(0.24),
            .clear,
        ],
        center: .topTrailing,
        startRadius: 40,
        endRadius: 520
    )

    static let scrim = Color(uiColor: .label).opacity(0.18)

    private static let glassBlue = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.08, green: 0.14, blue: 0.23, alpha: 1)
            : UIColor(red: 0.87, green: 0.93, blue: 0.99, alpha: 1)
    })
}
