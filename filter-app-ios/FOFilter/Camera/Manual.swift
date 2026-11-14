import Foundation

/// 수동 셔터 · ISO · 화이트밸런스의 눈금 (기기가 되는 범위 안에서 흔히 쓰는 값만)
enum Manual {
    private static let shutterDenoms: [Double] = [4, 8, 15, 24, 25, 30, 48, 50, 60, 96, 100, 120, 125, 250, 500, 1000, 2000, 4000, 8000]
    private static let isoList: [Float] = [25, 32, 40, 50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1000, 1250,
                                           1600, 2000, 2500, 3200, 4000, 5000, 6400, 8000, 10000, 12800]
    static let kelvins: [Float] = Array(stride(from: Float(2500), through: 10000, by: 100))

    /// 초 단위, 느린 것부터. `longest` 보다 길거나 `shortest` 보다 짧은 건 뺌
    static func shutters(shortest: Double, longest: Double) -> [Double] {
        let list = shutterDenoms.map { 1 / $0 }.filter { $0 >= shortest * 0.999 && $0 <= longest * 1.001 }
        return list.isEmpty ? [longest] : list
    }

    static func isos(min lo: Float, max hi: Float) -> [Float] {
        let list = isoList.filter { $0 >= lo && $0 <= hi }
        return list.isEmpty ? [lo] : list
    }

    /// 배수로 가장 가까운 눈금 (셔터 · ISO 는 스톱 단위라 로그로 잼)
    static func nearest<T: BinaryFloatingPoint>(_ list: [T], _ v: T) -> Int {
        guard v > 0 else { return 0 }
        var best = 0, bestD = Double.infinity
        for (i, x) in list.enumerated() where x > 0 {
            let d = abs(log(Double(x) / Double(v)))
            if d < bestD { best = i; bestD = d }
        }
        return best
    }

    static func shutterLabel(_ s: Double) -> String {
        guard s > 0 else { return "-" }
        return s >= 1 ? String(format: "%.0f\"", s) : "1/\(Int((1 / s).rounded()))"
    }
}
