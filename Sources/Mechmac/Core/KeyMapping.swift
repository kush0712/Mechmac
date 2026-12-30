import CoreGraphics

enum KeyZone: String, CaseIterable, Codable, Sendable {
    case alpha
    case space
    case enter
    case backspace
    case modifier
    case function
}

struct KeyEventInfo: Sendable {
    let keyCode: UInt16
    let isKeyDown: Bool
    let zone: KeyZone
    let pan: Float
}

enum KeyMapper {
    private static let modifierKeyCodes: Set<UInt16> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]

    private static let modifierFlagMap: [UInt16: CGEventFlags] = [
        54: .maskCommand,   // Right Cmd
        55: .maskCommand,   // Left Cmd
        56: .maskShift,     // Left Shift
        57: .maskAlphaShift,// Caps Lock
        58: .maskAlternate, // Left Option
        59: .maskControl,   // Left Control
        60: .maskShift,     // Right Shift
        61: .maskAlternate, // Right Option
        62: .maskControl,   // Right Control
        63: .maskSecondaryFn
    ]

    /// Column position normalized [-1, +1] across a standard ANSI MacBook keyboard.
    private static let columnPositions: [UInt16: Float] = [
        // Row 1 (Number row)
        50: -0.95, 18: -0.82, 19: -0.68, 20: -0.54, 21: -0.40, 23: -0.26,
        22: -0.10, 26: 0.05, 28: 0.20, 25: 0.34, 29: 0.48, 27: 0.62, 24: 0.76, 51: 0.92,
        // Row 2 (QWERTY)
        48: -0.92, 12: -0.76, 13: -0.62, 14: -0.48, 15: -0.34, 17: -0.20,
        16: -0.05, 32: 0.10, 34: 0.24, 31: 0.38, 35: 0.52, 33: 0.66, 30: 0.80, 42: 0.94,
        // Row 3 (ASDF)
        57: -0.92, 0: -0.74, 1: -0.60, 2: -0.46, 3: -0.32, 5: -0.18,
        4: -0.04, 38: 0.11, 40: 0.25, 37: 0.39, 41: 0.53, 39: 0.67, 36: 0.88,
        // Row 4 (ZXCV)
        56: -0.90, 6: -0.68, 7: -0.54, 8: -0.40, 9: -0.26, 11: -0.12,
        45: 0.02, 46: 0.16, 43: 0.30, 47: 0.44, 44: 0.58, 60: 0.84,
        // Bottom row + arrows
        63: -0.95, 59: -0.82, 58: -0.68, 55: -0.52, 49: 0.0,
        54: 0.45, 61: 0.60, 62: 0.70, 123: 0.72, 125: 0.82, 126: 0.82, 124: 0.94,
        // Esc & F-keys
        53: -0.95, 122: -0.82, 120: -0.68, 99: -0.54, 118: -0.40, 96: -0.25,
        97: -0.10, 98: 0.05, 100: 0.20, 101: 0.35, 109: 0.50, 103: 0.65, 111: 0.80
    ]

    static func zone(for keyCode: UInt16) -> KeyZone {
        switch keyCode {
        case 49:
            return .space
        case 36, 76:
            return .enter
        case 51, 117:
            return .backspace
        case 48, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63:
            return .modifier
        case 96, 97, 98, 99, 100, 101, 103, 105, 107, 109, 111, 113, 118, 120, 122,
             123, 124, 125, 126, 115, 116, 119, 121:
            return .function
        default:
            return .alpha
        }
    }

    static func pan(for keyCode: UInt16, width: Float) -> Float {
        let base = columnPositions[keyCode] ?? 0.0
        return max(-1.0, min(1.0, base * width))
    }

    static func isModifierKey(_ keyCode: UInt16) -> Bool {
        modifierKeyCodes.contains(keyCode)
    }

    static func isModifierDown(keyCode: UInt16, flags: CGEventFlags) -> Bool? {
        guard let mask = modifierFlagMap[keyCode] else { return nil }
        return flags.contains(mask)
    }
}
