import AVFoundation
import SwiftUI
import UIKit

/// 지금 화면이 폰 몸통 기준으로 몇 번(90도씩) 돌아가 있나 알려 줌.
/// 보통 폰은 화면 세로 = 몸통 세로라 늘 0. 아이폰 듀오는 접은 화면 · 펼친 화면이 몸통과 90도 어긋나 있어서
/// 화면 방향표로 바꾸면 틀린다(12-09 「세로로 들었는데 가로로 나와」). 그래서 애플 RotationCoordinator 의
/// 미리보기 각도(이 화면에 카메라 영상을 바로 세우려면 몇 도 돌려야 하나)로 잰다.
struct InterfaceProbe: UIViewRepresentable {
    let changed: (Int) -> Void
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.changed = changed; return v }
    func updateUIView(_ v: Probe, context: Context) { v.changed = changed }

    final class Probe: UIView {
        var changed: ((Int) -> Void)?
        private var lastRotates: Bool?
        private var coordinator: AnyObject?   // iOS 17 RotationCoordinator
        private var watch: NSKeyValueObservation?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            watch = nil; coordinator = nil
            guard window != nil else { return }
            // 몸통과 화면의 관계는 어느 카메라로 재도 같다 → 뒤 카메라 하나로 잰다
            if #available(iOS 17.0, *), let d = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) {
                let c = AVCaptureDevice.RotationCoordinator(device: d, previewLayer: layer)
                coordinator = c
                watch = c.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] c, _ in
                    let q = CameraController.faceQuarter(previewAngle: c.videoRotationAngleForHorizonLevelPreview)
                    DispatchQueue.main.async { self?.changed?(q) }
                }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard let scene = window?.windowScene else { return }
            // (카메라가 없으면 · 시뮬레이터 · 중력도 없으니 돌릴 것도 없다 → 0 그대로)
            // 접었다 폈다 해서 화면이 바뀌면 돌 수 있는지 다시 묻게 함
            let r = ScreenShape.rotates(scene.screen.bounds.size)
            if lastRotates != r { lastRotates = r; window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        }
    }
}

enum ScreenShape {
    /// 큰 화면(짧은 변 600pt 넘음 · 아이폰 듀오를 펼친 화면)은 손에 쥔 대로 화면을 돌린다.
    /// 보통 폰과 듀오를 접은 화면(466pt)은 세로 고정 · 아이콘만 돈다
    static func rotates(_ s: CGSize) -> Bool {
        min(s.width, s.height) > 600
    }
}

/// 잠금화면 카메라에서 PortraitLock 이 화면을 되돌려 돌린 횟수(90도씩). 카메라는 잰 화면 각도에서 이만큼 뺀다
private struct LockTurnKey: EnvironmentKey { static let defaultValue = 0 }
extension EnvironmentValues {
    var lockTurn: Int {
        get { self[LockTurnKey.self] }
        set { self[LockTurnKey.self] = newValue }
    }
}
