import AVFoundation

/// 영상 녹화 설정 한 벌. 고른 값은 다음에 켜도 그대로
struct VideoSpec: Codable, Equatable {
    enum Res: String, Codable, CaseIterable {
        case hd = "720p", fhd = "1080p", uhd = "4K"
        /// 센서 기준(가로) 크기
        var size: (w: Int32, h: Int32) {
            switch self { case .hd: (1280, 720); case .fhd: (1920, 1080); case .uhd: (3840, 2160) }
        }
    }
    enum Codec: String, Codable, CaseIterable {
        case h264 = "H.264", hevc = "HEVC"
        var type: AVVideoCodecType { self == .h264 ? .h264 : .hevc }
    }
    enum Quality: String, Codable, CaseIterable {
        case low = "LOW", std = "STD", high = "HIGH"
        var scale: Double { switch self { case .low: 0.5; case .std: 1; case .high: 2 } }
    }
    static let fpsOptions = [24, 25, 30, 60]

    var res: Res = .fhd
    var fps = 30
    var codec: Codec = .h264
    var quality: Quality = .std
    var stabilize = false

    /// 초당 비트 수. 1080p 30 H.264 표준이 약 17 Mbps (전과 같음). HEVC 는 같은 화질에 0.6 배
    func bitrate(width: Int, height: Int) -> Int {
        Int(Double(width * height) * Double(fps) * 0.27 * quality.scale * (codec == .hevc ? 0.6 : 1))
    }
    var mbps: Int { let s = res.size; return max(1, Int((Double(bitrate(width: Int(s.w), height: Int(s.h))) / 1_000_000).rounded())) }
    static func combo(_ r: Res, _ fps: Int) -> String { "\(r.rawValue)@\(fps)" }

    private static let key = "camera.videoSpec"
    static var saved: VideoSpec {
        guard let d = UserDefaults.standard.data(forKey: key), let v = try? JSONDecoder().decode(VideoSpec.self, from: d) else { return VideoSpec() }
        return v
    }
    func save() { if let d = try? JSONEncoder().encode(self) { UserDefaults.standard.set(d, forKey: Self.key) } }
}
