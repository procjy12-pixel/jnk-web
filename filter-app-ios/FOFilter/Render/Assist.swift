import CoreImage

/// 촬영 보조 표시 (미리보기에만 그리고 사진 · 영상엔 안 찍힘)
struct Assist: Equatable {
    var peaking = false
    var zebra = false
    var histogram = false

    static var saved: Assist {
        let d = UserDefaults.standard
        return Assist(peaking: d.bool(forKey: "assist.peaking"), zebra: d.bool(forKey: "assist.zebra"), histogram: d.bool(forKey: "assist.histogram"))
    }
    func save() {
        let d = UserDefaults.standard
        d.set(peaking, forKey: "assist.peaking"); d.set(zebra, forKey: "assist.zebra"); d.set(histogram, forKey: "assist.histogram")
    }

    /// 밝기 분포 (sRGB 바이트 → `bins` 칸, 가장 높은 칸이 1)
    static func histogram(rgba px: [UInt8], bins: Int = 48) -> [Float] {
        var h = [Float](repeating: 0, count: bins)
        guard px.count >= 4, bins > 0 else { return h }
        var i = 0
        while i + 3 < px.count {
            let y = 0.2126 * Float(px[i]) + 0.7152 * Float(px[i + 1]) + 0.0722 * Float(px[i + 2])
            h[min(bins - 1, Int(y / 256 * Float(bins)))] += 1
            i += 4
        }
        let top = h.max() ?? 0
        return top > 0 ? h.map { $0 / top } : h
    }
}

extension Renderer {
    /// 초점 피킹: 선명한 가장자리를 빨갛게
    func peaking(_ image: CIImage) -> CIImage {
        let E = image.extent
        guard E.width > 0, E.height > 0, !E.isInfinite else { return image }
        // 긴 변 1280 에서 재면 가볍고 선도 눈에 띄는 굵기
        let s = min(1, 1280 / max(E.width, E.height))
        let small = image.transformed(by: CGAffineTransform(translationX: -E.minX, y: -E.minY)).transformed(by: CGAffineTransform(scaleX: s, y: s))
        let zero = CIVector(x: 0, y: 0, z: 0, w: 0)
        // 바깥을 늘려 두지 않으면 사진 테두리 자체를 가장자리로 잡음
        let edges = small.clampedToExtent().applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 8]).cropped(to: small.extent)
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": zero, "inputGVector": zero, "inputBVector": zero,
                "inputAVector": CIVector(x: 3, y: 3, z: 3, w: 0),
                "inputBiasVector": CIVector(x: 1, y: 0.05, z: 0.05, w: -0.5)])
            .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": zero, "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
            .transformed(by: CGAffineTransform(scaleX: 1 / s, y: 1 / s))
            .transformed(by: CGAffineTransform(translationX: E.minX, y: E.minY))
        return edges.composited(over: image).cropped(to: E)
    }

    /// 제브라: 하얗게 날아간 곳에 빗금 (작업 색공간이 선형이라 0.90 ≈ 화면 밝기 95%)
    func zebra(_ image: CIImage, phase: Int) -> CIImage {
        let E = image.extent
        guard E.width > 0, E.height > 0, !E.isInfinite else { return image }
        let w = max(4, (max(E.width, E.height) / 110).rounded())
        let stripes = CIFilter(name: "CIStripesGenerator", parameters: [
            "inputCenter": CIVector(x: CGFloat(phase % 60) * w / 15, y: 0),
            "inputColor0": CIColor(red: 0, green: 0, blue: 0), "inputColor1": CIColor(red: 1, green: 1, blue: 1),
            "inputWidth": w, "inputSharpness": 1])?.outputImage?
            .transformed(by: CGAffineTransform(rotationAngle: .pi / 4)).cropped(to: E) ?? image
        let k: CGFloat = 40
        let lum = CIVector(x: 0.2126 * k, y: 0.7152 * k, z: 0.0722 * k, w: 0)
        let mask = image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": lum, "inputGVector": lum, "inputBVector": lum, "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBiasVector": CIVector(x: -0.90 * k, y: -0.90 * k, z: -0.90 * k, w: 0)])
            .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                                                         "inputMaxComponents": CIVector(x: 1, y: 1, z: 1, w: 1)])
        return stripes.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: mask]).cropped(to: E)
    }
}
