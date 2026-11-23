import Foundation

/// LUT 분류 (안드로이드판과 같음)
enum LutCategory: String, CaseIterable, Codable {
    case basic = "기본", film = "필름", leica = "클래식", ricoh = "시네마", mine = "내 LUT"
}

/// 직접 만든 룩 (틸앤오렌지 · 리코 시네마 옐로우). 색 변환만 정의하고 LUT 로 구워서 씁니다.
/// 라이카 룩은 사진에서 피팅한 LUT 파일이라 `Presets` 에 있습니다.
/// 그레인·비네팅은 위치에 따라 달라지는 효과라 룩마다 기본값만 두고 렌더러에서 따로 입힙니다.
enum Look: String, CaseIterable {
    case original = "ORIGINAL"
    case tealOrange = "TEAL_ORANGE"
    case cinemaYellow = "RICOH_CINEMA_YELLOW"
    // 필름 팩 (PRO)
    case warm400 = "WARM_400", tungsten800 = "TUNGSTEN_800", greenChrome = "GREEN_CHROME", ccd = "CCD_DIGI"
    case disposable = "DISPOSABLE", bleach = "BLEACH_BYPASS", hiconMono = "HICON_MONO", instant = "INSTANT"

    var label: String {
        switch self {
        case .original: "원본"; case .tealOrange: "틸앤오렌지"; case .cinemaYellow: "시네마 옐로우"
        case .warm400: "웜 필름 400"; case .tungsten800: "텅스텐 800"; case .greenChrome: "그린 크롬"; case .ccd: "CCD 디카"
        case .disposable: "일회용 카메라"; case .bleach: "블리치 바이패스"; case .hiconMono: "하이콘 흑백"; case .instant: "인스턴트"
        }
    }
    var sub: String {
        switch self {
        case .original: "Original"; case .tealOrange: "Teal & Orange"; case .cinemaYellow: "Cinema Yellow"
        case .warm400: "Warm 400"; case .tungsten800: "Tungsten 800"; case .greenChrome: "Green Chrome"; case .ccd: "CCD Digicam"
        case .disposable: "Disposable"; case .bleach: "Bleach Bypass"; case .hiconMono: "High-con Mono"; case .instant: "Instant"
        }
    }
    var grain: Float {
        switch self {
        case .cinemaYellow: 0.35; case .warm400: 0.25; case .tungsten800: 0.3; case .greenChrome: 0.2
        case .disposable: 0.45; case .bleach: 0.25; case .hiconMono: 0.4; case .instant: 0.2
        default: 0
        }
    }
    var vignette: Float {
        switch self {
        case .original, .ccd: 0; case .tealOrange: 0.15; case .cinemaYellow: 0.3
        case .warm400: 0.2; case .tungsten800: 0.25; case .greenChrome: 0.2; case .disposable: 0.42
        case .bleach: 0.3; case .hiconMono: 0.35; case .instant: 0.3
        }
    }
    var category: LutCategory {
        switch self { case .original, .tealOrange: .basic; case .cinemaYellow: .ricoh; default: .film }
    }
    var key: String { "look:\(rawValue)" }

    func bake() -> Lut3D { Lut3D.bake(title: sub) { Looks.color(self, $0, $1, $2) } }
}

/// 같이 넣은 라이카 룩 LUT (Resources/luts/leica — 안드로이드판 assets 와 같은 파일)
struct Preset {
    let path: String, name: String, sub: String, category: LutCategory, grain: Float, vignette: Float
    var key: String { "preset:\(path)" }
}

enum Presets {
    static let all: [Preset] = [
        Preset(path: "leica/leica_teal", name: "딥 틸", sub: "Deep Teal", category: .leica, grain: 0, vignette: 0.36),
        Preset(path: "leica/leica_silver", name: "모노 실버", sub: "Mono Silver", category: .leica, grain: 0, vignette: 0.34),
        Preset(path: "leica/leica_contemporary", name: "컨템퍼러리", sub: "Contemporary", category: .leica, grain: 0, vignette: 0.27),
        Preset(path: "leica/leica_classic", name: "클래식", sub: "Classic", category: .leica, grain: 0, vignette: 0.25),
    ]
}

enum Looks {
    static func color(_ look: Look, _ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> {
        switch look {
        case .original: return SIMD3(r, g, b)
        case .tealOrange: return tealOrange(r, g, b)
        case .cinemaYellow: return cinemaYellow(r, g, b)
        case .warm400: return warm400(r, g, b)
        case .tungsten800: return tungsten800(r, g, b)
        case .greenChrome: return greenChrome(r, g, b)
        case .ccd: return ccd(r, g, b)
        case .disposable: return disposable(r, g, b)
        case .bleach: return bleach(r, g, b)
        case .hiconMono: return hiconMono(r, g, b)
        case .instant: return instant(r, g, b)
        }
    }

    // ── 시네마 옐로우 (리코 GR 의 이미지 컨트롤을 참고한 근사치):
    //    옛 필름 영화처럼 전체가 호박빛, 밝은 곳은 금빛, 파랑은 채도를 빼 청록 쪽으로,
    //    그림자는 살짝 올리브, 부드러운 대비에 블랙을 조금 띄움.
    static func cinemaYellow(_ r0: Float, _ g0: Float, _ b0: Float) -> SIMD3<Float> {
        var r = sCurve(clamp01(r0), 0.25)
        var g = sCurve(clamp01(g0), 0.25)
        var b = sCurve(clamp01(b0), 0.25)

        let blue = clamp01((b - max(r, g)) * 3)
        let s = saturate(r, g, b, 0.82 - 0.3 * blue)
        r = s.x; g = s.y; b = s.z
        g += 0.02 * blue * b

        let l = clamp01(luma(r, g, b))
        let mid = 4 * l * (1 - l)
        let hi = l * l
        r += 0.02 * mid + 0.045 * hi
        g += 0.025 * mid + 0.04 * hi
        b -= 0.05 * mid + 0.085 * hi

        let sh = (1 - l) * (1 - l)
        r -= 0.004 * sh; g += 0.014 * sh; b += 0.004 * sh

        return SIMD3(0.04 + 0.92 * r, 0.04 + 0.92 * g, 0.035 + 0.9 * b)
    }

    // ── 틸앤오렌지: 차가운 색은 청록으로, 따뜻한 색(피부)은 오렌지로 벌려 놓습니다.
    static func tealOrange(_ r0: Float, _ g0: Float, _ b0: Float) -> SIMD3<Float> {
        var r = r0, g = g0, b = b0
        let warm = clamp01((r - b) * 2.2)
        let cool = clamp01((b - r) * 2 + (g - r) * 0.8)
        r += -0.12 * cool + 0.07 * warm
        g += 0.02 * cool + 0.01 * warm
        b += 0.07 * cool - 0.10 * warm

        // 순백·순흑은 물들지 않게, 중간 밝기 쪽에만 톤을 얹습니다.
        let l = luma(r, g, b)
        let sh = (1 - l) * (1 - l) * l * 3
        let hi = l * l * (1 - l) * 3
        r += -0.06 * sh + 0.06 * hi
        g += 0.02 * sh + 0.015 * hi
        b += 0.07 * sh - 0.07 * hi

        r = sCurve(clamp01(r), 0.35)
        g = sCurve(clamp01(g), 0.35)
        b = sCurve(clamp01(b), 0.35)
        return saturate(r, g, b, 1.12)
    }

    // ── 필름 팩 (PRO). 실제 필름을 흉내 낸 근사치이고 제품 이름은 쓰지 않습니다.

    private static func curve(_ c: SIMD3<Float>, _ k: Float) -> SIMD3<Float> {
        SIMD3(sCurve(clamp01(c.x), k), sCurve(clamp01(c.y), k), sCurve(clamp01(c.z), k))
    }
    /// 블랙을 띄우고 화이트를 낮춤 (바랜 필름)
    private static func levels(_ c: SIMD3<Float>, black: Float, white: Float) -> SIMD3<Float> {
        SIMD3(repeating: black) + c * (white - black)
    }

    /// 웜 필름 400: 피부는 따뜻하게, 채도는 살짝 낮춰 파스텔, 대비는 부드럽게
    static func warm400(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> {
        var c = saturate(r, g, b, 0.86)
        let l = luma(c.x, c.y, c.z)
        let hi = l * l
        c += SIMD3(0.035 + 0.02 * hi, 0.012 + 0.01 * hi, -0.03 - 0.02 * hi)
        c = curve(c, 0.15)
        return levels(c, black: 0.05, white: 0.97)
    }

    /// 텅스텐 800: 밤 조명용 필름. 전체가 푸르고 하이라이트는 청록빛, 대비는 또렷하게
    static func tungsten800(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> {
        var c = SIMD3(r * 0.92, g * 0.98, min(b * 1.1 + 0.02, 1))
        let l = luma(c.x, c.y, c.z)
        let sh = (1 - l) * (1 - l)
        c += SIMD3(-0.02 * sh, 0.01 * sh, 0.05 * sh)
        c = saturate(c.x, c.y, c.z, 1.05)
        c = curve(c, 0.35)
        return levels(c, black: 0.03, white: 0.98)
    }

    /// 그린 크롬: 채도를 눌러 차분하게, 초록은 청록 쪽으로, 그림자는 초록빛
    static func greenChrome(_ r0: Float, _ g0: Float, _ b0: Float) -> SIMD3<Float> {
        var c = saturate(r0, g0, b0, 0.78)
        let green = clamp01((c.y - max(c.x, c.z)) * 3)
        c += SIMD3(-0.03 * green, 0, 0.04 * green)
        let l = luma(c.x, c.y, c.z)
        let sh = (1 - l) * (1 - l)
        c += SIMD3(-0.01 * sh, 0.025 * sh, 0.01 * sh)
        c = curve(c, 0.3)
        return levels(c, black: 0.035, white: 0.97)
    }

    /// CCD 디카: 2000년대 디지털카메라. 차가운 화이트밸런스, 쨍한 채도, 밝은 곳은 하얗게 날림
    static func ccd(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> {
        var c = SIMD3(r * 0.97 * 1.08, g * 1.08, (b * 1.05 + 0.02) * 1.08)
        c = saturate(c.x, c.y, c.z, 1.25)
        return curve(c, 0.25)
    }

    /// 일회용 카메라: 노랑·초록으로 기운 색, 센 대비, 블랙은 살짝 뜸
    static func disposable(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> {
        var c = SIMD3(r + 0.03, g + 0.035, b - 0.06)
        c = saturate(c.x, c.y, c.z, 1.1)
        c = curve(c, 0.45)
        return levels(c, black: 0.04, white: 0.98)
    }

    /// 블리치 바이패스: 은을 남긴 현상. 채도는 크게 빼고 대비는 세게
    static func bleach(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> {
        var c = saturate(r, g, b, 0.45)
        c += SIMD3(-0.005, 0, 0.01)
        return curve(c, 0.55)
    }

    /// 하이콘 흑백: 노출을 살짝 올리고 대비를 세게
    static func hiconMono(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> {
        let l = clamp01(0.3 * r + 0.6 * g + 0.1 * b)
        let v = sCurve(sCurve(l, 0.7), 0.4)
        return SIMD3(repeating: v)
    }

    /// 인스턴트: 바랜 블랙, 청록 그림자, 따뜻한 하이라이트, 부드러운 대비
    static func instant(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> {
        var c = saturate(r, g, b, 0.85)
        let l = luma(c.x, c.y, c.z)
        let sh = (1 - l) * (1 - l), hi = l * l
        c += SIMD3(-0.03 * sh + 0.04 * hi, 0.015 * sh + 0.02 * hi, 0.04 * sh - 0.04 * hi)
        return levels(c, black: 0.1, white: 0.93)
    }

    static func saturate(_ r: Float, _ g: Float, _ b: Float, _ s: Float) -> SIMD3<Float> {
        let l = luma(r, g, b)
        return SIMD3(l + (r - l) * s, l + (g - l) * s, l + (b - l) * s)
    }
}
