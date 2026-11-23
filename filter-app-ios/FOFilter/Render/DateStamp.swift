import CoreImage
import Foundation

/// 필름 카메라 날짜 스탬프: 오른쪽 아래에 주황 숫자 ('25 11 23) + 번진 빛
extension Renderer {
    private static let stampLock = NSLock()
    nonisolated(unsafe) private static var stampCache: (key: String, image: CIImage)?

    static func stampText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "''yy MM dd"
        return f.string(from: date)
    }

    func dateStamp(_ image: CIImage, date: Date = Date()) -> CIImage {
        let E = image.extent
        guard E.width > 0, E.height > 0, !E.isInfinite else { return image }
        let size = max(10, (min(E.width, E.height) * 0.036).rounded())
        let text = Self.stampText(date)
        let key = "\(text)|\(size)"
        Self.stampLock.lock()
        var stamp = Self.stampCache?.key == key ? Self.stampCache?.image : nil
        Self.stampLock.unlock()
        if stamp == nil {
            guard let glyphs = CIFilter(name: "CITextImageGenerator", parameters: [
                "inputText": text, "inputFontName": "Menlo-Bold", "inputFontSize": size, "inputScaleFactor": 1,
            ])?.outputImage else { return image }
            let zero = CIVector(x: 0, y: 0, z: 0, w: 0)
            // 글자 모양(알파)만 살리고 색은 주황으로
            let orange = glyphs.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": zero, "inputGVector": zero, "inputBVector": zero,
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: 1, y: 0.52, z: 0.12, w: 0)])
            let glow = orange.applyingGaussianBlur(sigma: Double(size) * 0.22)
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.75)])
            let s = orange.composited(over: glow).cropped(to: orange.extent.insetBy(dx: -size, dy: -size))
            stamp = s.transformed(by: CGAffineTransform(translationX: -orange.extent.minX, y: -orange.extent.minY))
            Self.stampLock.lock(); Self.stampCache = (key, stamp!); Self.stampLock.unlock()
        }
        guard let st = stamp else { return image }
        let w = st.extent.maxX   // 번짐 포함 전 글자 폭은 원점 기준
        let margin = (min(E.width, E.height) * 0.045).rounded()
        let placed = st.transformed(by: CGAffineTransform(translationX: E.maxX - margin - w, y: E.minY + margin))
        return placed.composited(over: image).cropped(to: E)
    }
}
