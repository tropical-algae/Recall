import Carbon.HIToolbox

enum DirectionKeys: String {
    case arrowsOnly, wasd, both

    static let arrows: [Int: Direction] = [kVK_UpArrow: .up, kVK_DownArrow: .down, kVK_LeftArrow: .left, kVK_RightArrow: .right]
    static let letters: [Int: Direction] = [kVK_ANSI_W: .up, kVK_ANSI_S: .down, kVK_ANSI_A: .left, kVK_ANSI_D: .right]

    var label: String {
        switch self {
        case .arrowsOnly: return "方向键"
        case .wasd: return "WASD"
        case .both: return "方向键或 WASD"
        }
    }

    func direction(_ code: Int) -> Direction? {
        if self != .wasd, let arrow = Self.arrows[code] { return arrow }
        return self == .arrowsOnly ? nil : Self.letters[code]
    }
}
