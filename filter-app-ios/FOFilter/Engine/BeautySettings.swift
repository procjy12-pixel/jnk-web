import Foundation

/// 얼굴 뷰티: 피부 보정 · 피부 톤 · 갸름하게 · 눈 크게 (0...1, 0 이면 안 함)
struct Beauty: Codable, Equatable {
    var smooth: Float = 0
    var tone: Float = 0
    var slim: Float = 0
    var eyes: Float = 0

    var active: Bool { smooth > 0.001 || tone > 0.001 || slim > 0.001 || eyes > 0.001 }
    /// 얼굴 모양을 바꾸는 것 (PRO)
    var reshapes: Bool { slim > 0.001 || eyes > 0.001 }
}
