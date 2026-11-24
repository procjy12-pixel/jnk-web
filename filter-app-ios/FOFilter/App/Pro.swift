import Foundation

/// 무료 · PRO 나누기. 미리보기는 다 써 볼 수 있고, 찍거나 저장할 때 PRO 가 필요합니다.
enum Pro {
    /// 무료로 쓰는 룩 (나머지 기본 룩 · 클래식 · 필름 팩은 PRO)
    static let freeKeys: Set<String> = [Look.original.key, Look.tealOrange.key, Look.cinemaYellow.key, "preset:leica/leica_classic"]

    /// 내가 만든 · 가져온 LUT 는 쓰는 건 무료 (만들기 · 가져오기가 PRO)
    static func lockedLut(_ key: String?) -> Bool {
        guard let k = key, !k.hasPrefix("file:") else { return false }
        return !freeKeys.contains(k)
    }

    static func reasons(settings s: Settings, lutName: String? = nil) -> [String] {
        var r: [String] = []
        if lockedLut(s.lutKey) { r.append("\(lutName ?? s.lutName) 필터") }
        if s.halation > 0.001 { r.append("할레이션") }
        if s.dateStamp { r.append("날짜 스탬프") }
        if s.beauty.slim > 0.001 { r.append("갸름하게") }
        if s.beauty.eyes > 0.001 { r.append("눈 크게") }
        return r
    }

    static func reasons(video v: VideoSpec) -> [String] {
        var r: [String] = []
        if v.res == .uhd { r.append("4K") }
        if v.fps >= 60 { r.append("60프레임") }
        if v.codec == .hevc { r.append("HEVC") }
        if v.quality == .high { r.append("높은 비트레이트") }
        return r
    }

    /// 무료 사용자의 잠금화면 카메라로 넘길 설정 (PRO 기능은 뺌)
    static func freeOnly(_ s: Settings) -> Settings {
        var n = s
        if lockedLut(n.lutKey) { n.lutKey = Look.original.key; n.lutName = Look.original.label }
        n.halation = 0
        n.dateStamp = false
        n.beauty.slim = 0; n.beauty.eyes = 0
        return n
    }

    /// 결제 화면에 보일 혜택
    static let benefits: [(icon: String, title: String, detail: String)] = [
        ("camera.filters", "필름 룩 전부", "웜 필름 400 · 텅스텐 800 · 그린 크롬 · CCD 디카 · 일회용 카메라 등 11종"),
        ("sun.max.trianglebadge.exclamationmark", "할레이션 · 날짜 스탬프", "밝은 곳에 번지는 붉은 빛, 필름 카메라 주황 날짜"),
        ("face.smiling", "뷰티 · 얼굴 모양", "피부 보정 · 톤은 무료, 갸름하게 · 눈 크게는 PRO"),
        ("dial.medium", "수동 카메라", "셔터 · ISO · 화이트밸런스 · 틴트 · 초점"),
        ("scope", "촬영 보조", "초점 피킹 · 제브라 · 히스토그램"),
        ("video", "시네마 영상", "4K · 60프레임 · HEVC · 높은 비트레이트"),
        ("square.and.arrow.down.on.square", "내 LUT", ".cube 가져오기 · 보정값을 LUT 로 저장"),
    ]
}
