import SwiftUI
import UIKit

/// 지금 화면(씬)이 어느 쪽으로 돌아가 있나 알려 줌. 아이폰 듀오를 펼친 큰 화면에서만 실제로 돈다.
struct InterfaceProbe: UIViewRepresentable {
    let changed: (UIInterfaceOrientation) -> Void
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.changed = changed; return v }
    func updateUIView(_ v: Probe, context: Context) { v.changed = changed }

    final class Probe: UIView {
        var changed: ((UIInterfaceOrientation) -> Void)?
        private var lastSquare: Bool?
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let scene = window?.windowScene else { return }
            // 접었다 폈다 해서 화면이 바뀌면 돌 수 있는지 다시 묻게 함
            let sq = ScreenShape.rotates(scene.screen.bounds.size)
            if lastSquare != sq { lastSquare = sq; window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            let o = scene.effectiveGeometry.interfaceOrientation
            DispatchQueue.main.async { self.changed?(o) }
        }
    }
}

enum ScreenShape {
    /// 네모에 가까운 큰 화면(가로:세로 0.6 넘음 · 아이폰 듀오를 펼친 화면)은 손에 쥔 대로 화면을 돌린다. 보통 폰은 세로 고정
    static func rotates(_ s: CGSize) -> Bool {
        let short = min(s.width, s.height), long = max(s.width, s.height)
        return long > 0 && short / long > 0.6
    }
}
