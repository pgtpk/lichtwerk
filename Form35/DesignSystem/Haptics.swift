import CoreHaptics

/// Haptische Rückmeldungen über Core Haptics. Vollständig abschaltbar.
@MainActor
final class Haptics {
    var isEnabled = true
    private var engine: CHHapticEngine?

    init() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        engine = try? CHHapticEngine()
        engine?.isAutoShutdownEnabled = true
    }

    /// Auslöser: kurz und hart.
    func shutter() { play(intensity: 1, sharpness: 0.9) }

    /// Fester Druck: Ein Wert wechselt zwischen Automatik und Hand.
    func press() { play(intensity: 0.8, sharpness: 0.35) }

    /// Rastung eines Einstellrads.
    func detent() { play(intensity: 0.45, sharpness: 0.6) }

    private func play(intensity: Float, sharpness: Float) {
        guard isEnabled, let engine else { return }
        do {
            try engine.start()
            let event = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
                ],
                relativeTime: 0
            )
            let pattern = try CHHapticPattern(events: [event], parameters: [])
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            // Haptik ist optional; ein Fehler darf die Aufnahme nicht stören.
        }
    }
}
