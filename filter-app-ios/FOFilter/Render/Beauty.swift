import CoreImage
import Vision

/// 찾은 얼굴 하나. 좌표는 이미지 안 0...1, Core Image 처럼 왼쪽 아래가 원점
struct FaceShape: Equatable {
    var box: CGRect
    var leftEye: CGPoint, rightEye: CGPoint
    var eyeSize: CGFloat          // 눈 가로 폭 (이미지 가로 기준 0...1)
    var mouth: CGPoint
    var chin: CGPoint             // 턱 끝
    var jawWidth: CGFloat         // 턱선 폭 (0...1)
}

/// 얼굴 찾기. 미리보기·녹화는 지난 결과를 쓰고 뒤에서 새로 찾음(프레임마다 멈추지 않게),
/// 사진·편집은 그 자리에서 찾음
final class FaceFinder {
    static let shared = FaceFinder()
    private let lock = NSLock()
    private var live: [FaceShape] = []
    private var busy = false
    private var lastStill: (CIImage, [FaceShape])?
    private let queue = DispatchQueue(label: "face.finder", qos: .userInitiated)

    func faces(in image: CIImage, live isLive: Bool) -> [FaceShape] {
        if isLive {
            lock.lock(); let f = live; let b = busy; if !b { busy = true }; lock.unlock()
            if !b {
                let small = Self.small(image)
                queue.async {
                    let found = Self.detect(small)
                    self.lock.lock(); self.live = found; self.busy = false; self.lock.unlock()
                }
            }
            return f
        }
        lock.lock(); let last = lastStill; lock.unlock()
        if let last, last.0 === image { return last.1 }
        let found = Self.detect(Self.small(image))
        lock.lock(); lastStill = (image, found); lock.unlock()
        return found
    }

    /// 찾기는 긴 변 640 으로 (빠르고 충분함). 원점도 0 으로
    private static func small(_ image: CIImage) -> CIImage {
        let e = image.extent
        let s = min(1, 640 / max(e.width, e.height))
        return image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
            .transformed(by: CGAffineTransform(scaleX: s, y: s))
    }

    static func detect(_ image: CIImage) -> [FaceShape] {
        let req = VNDetectFaceLandmarksRequest()
        let h = VNImageRequestHandler(ciImage: image, orientation: .up, options: [:])
        guard (try? h.perform([req])) != nil, let obs = req.results else { return [] }
        let size = image.extent.size
        guard size.width > 0, size.height > 0 else { return [] }
        return obs.prefix(4).compactMap { o -> FaceShape? in
            guard let lm = o.landmarks, let le = lm.leftEye, let re = lm.rightEye else { return nil }
            // 랜드마크 → 이미지 0...1 (Vision 도 왼쪽 아래 원점)
            func pts(_ r: VNFaceLandmarkRegion2D) -> [CGPoint] {
                r.pointsInImage(imageSize: size).map { CGPoint(x: $0.x / size.width, y: $0.y / size.height) }
            }
            func center(_ p: [CGPoint]) -> CGPoint {
                CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count))
            }
            let l = pts(le), r = pts(re)
            guard !l.isEmpty, !r.isEmpty else { return nil }
            let lw = (l.map(\.x).max()! - l.map(\.x).min()!), rw = (r.map(\.x).max()! - r.map(\.x).min()!)
            let box = o.boundingBox
            let mouth = lm.outerLips.map { center(pts($0)) } ?? CGPoint(x: box.midX, y: box.minY + box.height * 0.25)
            var chin = CGPoint(x: box.midX, y: box.minY)
            var jaw = box.width * 0.8
            if let c = lm.faceContour.map(pts), c.count > 2 {
                chin = c.min { $0.y < $1.y } ?? chin
                jaw = (c.map(\.x).max()! - c.map(\.x).min()!)
            }
            return FaceShape(box: box, leftEye: center(l), rightEye: center(r), eyeSize: max(lw, rw),
                             mouth: mouth, chin: chin, jawWidth: jaw)
        }
    }
}

extension Renderer {
    /// 잘라 낸 원본에 뷰티 (색 입히기 전에)
    func beauty(_ image: CIImage, _ b: Beauty, live: Bool) -> CIImage {
        guard b.active else { return image }
        let faces = FaceFinder.shared.faces(in: image, live: live)
        guard !faces.isEmpty else { return image }
        let e = image.extent
        var out = image
        if b.slim > 0.001 || b.eyes > 0.001 {
            for f in faces { out = reshape(out, f, b, e) }
        }
        if b.smooth > 0.001 || b.tone > 0.001 {
            out = skin(out, faces, b, e)
        }
        return out.cropped(to: e)
    }

    // MARK: 모양 (갸름 · 눈)

    private static let slimKernel = CIWarpKernel(source: """
    kernel vec2 slim(vec2 c, vec2 r, float s) {
        vec2 p = destCoord();
        vec2 d = (p - c) / r;
        float w = clamp(1.0 - dot(d, d), 0.0, 1.0);
        w = w * w;
        return vec2(c.x + (p.x - c.x) * (1.0 + s * w), p.y + (p.y - c.y) * s * w * 0.25);
    }
    """)

    private static let eyeKernel = CIWarpKernel(source: """
    kernel vec2 eye(vec2 c, float r, float s) {
        vec2 p = destCoord();
        float d = distance(p, c) / r;
        float w = clamp(1.0 - d * d, 0.0, 1.0);
        return c + (p - c) * (1.0 - s * w);
    }
    """)

    private func reshape(_ image: CIImage, _ f: FaceShape, _ b: Beauty, _ e: CGRect) -> CIImage {
        func px(_ p: CGPoint) -> CIVector { CIVector(x: e.minX + p.x * e.width, y: e.minY + p.y * e.height) }
        var out = image.clampedToExtent()
        let faceW = f.box.width * e.width, faceH = f.box.height * e.height
        if b.slim > 0.001, let k = Self.slimKernel {
            // 턱 · 볼 아래쪽을 얼굴 가운데로 모음 (입과 턱 사이가 중심)
            let c = CGPoint(x: (f.mouth.x + f.chin.x) / 2, y: (f.mouth.y * 0.4 + f.chin.y * 0.6))
            let r = CIVector(x: max(f.jawWidth * e.width, faceW) * 0.75, y: faceH * 0.55)
            let s = CGFloat(b.slim) * 0.2
            out = k.apply(extent: out.extent, roiCallback: { _, rect in rect.insetBy(dx: -r.x * 0.3, dy: -r.y * 0.3) },
                          image: out, arguments: [px(c), r, s]) ?? out
        }
        if b.eyes > 0.001, let k = Self.eyeKernel {
            let r = max(f.eyeSize * e.width * 1.1, 4)
            let s = CGFloat(b.eyes) * 0.22
            for p in [f.leftEye, f.rightEye] {
                out = k.apply(extent: out.extent, roiCallback: { _, rect in rect.insetBy(dx: -r, dy: -r) },
                              image: out, arguments: [px(p), r, s]) ?? out
            }
        }
        return out.cropped(to: e)
    }

    // MARK: 피부

    /// 원본 · 흐린 것 · 피부 가리개 → 결이 큰 곳(눈썹·속눈썹·머리카락 경계)은 남기고 잔결만 고르게, 피부만 살짝 밝게
    private static let skinKernel = CIColorKernel(source: """
    kernel vec4 skin(__sample o, __sample b, __sample m, float amt, float tone) {
        float d = length(o.rgb - b.rgb);
        float keep = smoothstep(0.05, 0.2, d);
        float w = m.r * amt * (1.0 - keep);
        vec3 c = mix(o.rgb, b.rgb, w);
        // 톤: 피부만 밝고 맑게 (붉은기 조금 덜고, 밝은 쪽으로 들어 올림)
        float t = m.r * tone;
        float lum = dot(c, vec3(0.299, 0.587, 0.114));
        vec3 clean = mix(c, vec3(lum) * vec3(1.02, 1.0, 0.99), 0.18);
        clean = clean + (1.0 - clean) * 0.22;
        c = mix(c, clean, t);
        return vec4(c, o.a);
    }
    """)

    private func skin(_ image: CIImage, _ faces: [FaceShape], _ b: Beauty, _ e: CGRect) -> CIImage {
        guard let k = Self.skinKernel else { return image }
        var mask = CIImage(color: .black).cropped(to: e)
        var maxFace: CGFloat = 0
        for f in faces {
            let w = f.box.width * e.width, h = f.box.height * e.height
            maxFace = max(maxFace, w)
            let c = CGPoint(x: e.minX + f.box.midX * e.width, y: e.minY + (f.box.midY + f.box.height * 0.05) * e.height)
            // 얼굴 타원 (가장자리는 부드럽게)
            var oval = ellipse(center: c, rx: w * 0.58, ry: h * 0.72, inner: 0.62)
            // 눈 · 입은 빼서 선명하게
            for p in [f.leftEye, f.rightEye] {
                let pc = CGPoint(x: e.minX + p.x * e.width, y: e.minY + p.y * e.height)
                oval = oval.applyingFilter("CIMultiplyCompositing", parameters: [
                    kCIInputBackgroundImageKey: hole(center: pc, rx: f.eyeSize * e.width * 0.95, ry: f.eyeSize * e.width * 0.6, e)])
            }
            let mc = CGPoint(x: e.minX + f.mouth.x * e.width, y: e.minY + f.mouth.y * e.height)
            oval = oval.applyingFilter("CIMultiplyCompositing", parameters: [
                kCIInputBackgroundImageKey: hole(center: mc, rx: w * 0.24, ry: h * 0.1, e)])
            mask = oval.applyingFilter("CILightenBlendMode", parameters: [kCIInputBackgroundImageKey: mask]).cropped(to: e)
        }
        // 흐림 크기는 얼굴 크기에 맞춰 (멀리 있는 얼굴엔 약하게)
        let sigma = max(1.5, Double(maxFace) * 0.02)
        let blurred = image.clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: e)
        return k.apply(extent: e, arguments: [image, blurred, mask, CGFloat(b.smooth), CGFloat(b.tone)]) ?? image
    }

    /// 흰 타원 (가운데 1 → 가장자리 0)
    private func ellipse(center c: CGPoint, rx: CGFloat, ry: CGFloat, inner: CGFloat) -> CIImage {
        let g = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: 0, y: 0), "inputRadius0": inner * 100, "inputRadius1": 100,
            "inputColor0": CIColor.white, "inputColor1": CIColor.black])!.outputImage!
        return g.transformed(by: CGAffineTransform(scaleX: rx / 100, y: ry / 100)
            .concatenating(CGAffineTransform(translationX: c.x, y: c.y)))
    }

    /// 검은 구멍 (나머지는 흰색)
    private func hole(center c: CGPoint, rx: CGFloat, ry: CGFloat, _ e: CGRect) -> CIImage {
        let g = CIFilter(name: "CIRadialGradient", parameters: [
            "inputCenter": CIVector(x: 0, y: 0), "inputRadius0": 55, "inputRadius1": 100,
            "inputColor0": CIColor.black, "inputColor1": CIColor.white])!.outputImage!
        return g.transformed(by: CGAffineTransform(scaleX: rx / 100, y: ry / 100)
            .concatenating(CGAffineTransform(translationX: c.x, y: c.y))).cropped(to: e)
    }
}
