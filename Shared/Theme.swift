import SwiftUI

/// Farben aus dem Entwurf „Daniels iPhone-Zentrale“. App und Live-Aktivität nutzen dieselben.
enum Theme {
    /// Warme, helle Fläche hinter allem.
    static let background = Color(red: 0xF5 / 255, green: 0xF3 / 255, blue: 0xEE / 255)
    /// Dunkelblau für Text und Hauptknopf.
    static let ink = Color(red: 0x1B / 255, green: 0x2A / 255, blue: 0x41 / 255)
    /// Grün für Erledigtes und „Einkauf läuft“.
    static let green = Color(red: 0x2E / 255, green: 0x7D / 255, blue: 0x5B / 255)
    /// Hellgrün hinter dem Plus-Knopf.
    static let greenSoft = Color(red: 0xE7 / 255, green: 0xF2 / 255, blue: 0xEC / 255)
    /// Grau für Nebentexte und Zähler.
    static let muted = Color(red: 0x6B / 255, green: 0x75 / 255, blue: 0x85 / 255)
    /// Grau für abgehakte Artikel und leere Kreise.
    static let faded = Color(red: 0x9A / 255, green: 0xA4 / 255, blue: 0xB2 / 255)
    /// Hintergrund der nicht gewählten Laden-Knöpfe.
    static let chip = Color(red: 0xEF / 255, green: 0xEC / 255, blue: 0xE4 / 255)
    /// Trennlinien.
    static let line = Color(red: 0xE4 / 255, green: 0xE0 / 255, blue: 0xD6 / 255)
    static let rowLine = Color(red: 0xF0 / 255, green: 0xED / 255, blue: 0xE6 / 255)
}
