import AppKit
import SwiftUI

enum Theme {
    static let accent = Color("AccentColor")
    static let controlAccent = adaptive(light: (0.075, 0.35, 0.36), dark: (0.08, 0.38, 0.39))
    static let canvas = adaptive(light: (0.965, 0.957, 0.931), dark: (0.075, 0.088, 0.091))
    static let surface = adaptive(light: (0.994, 0.990, 0.975), dark: (0.115, 0.128, 0.130))
    static let paper = adaptive(light: (0.998, 0.992, 0.969), dark: (0.145, 0.154, 0.151))
    static let heroTint = adaptive(light: (0.77, 0.88, 0.85), dark: (0.10, 0.23, 0.23))
    static let hairline = Color.primary.opacity(0.10)

    private static func adaptive(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: value.0, green: value.1, blue: value.2, alpha: 1)
        })
    }
}

extension View {
    func card() -> some View {
        background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.hairline, lineWidth: 1))
            .shadow(color: .black.opacity(0.055), radius: 8, y: 3)
    }
}

struct ListeningEstimate: View {
    let characters: Int
    let speed: Double

    var body: some View {
        if let duration = NarrationEstimate.label(characters: characters, speed: speed) {
            Label("About \(duration) listening", systemImage: "headphones")
                .font(.caption).foregroundStyle(.secondary)
                .help("A rough listening-length estimate based on text length and pace. Actual duration varies by voice and text; this is not conversion time.")
        }
    }
}

struct Eyebrow: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.3).foregroundStyle(.secondary)
    }
}
