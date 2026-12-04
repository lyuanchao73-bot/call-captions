import Foundation

struct SubtitleLine: Identifiable, Equatable {
    let id: String
    let role: String      // "her" | "him"
    let name: String?     // 可选说话人名字，没有时只显示文字
    let display: String
    let at: Double
}

struct LiveSubtitleResponse: Decodable {
    struct RawLine: Decodable {
        let role: String?
        let name: String?
        let display: String
        let at: Double?
    }

    let active: Bool
    let callId: String?
    let status: String?
    let partner: String?
    let lines: [RawLine]
    let updatedAt: Double?
}
