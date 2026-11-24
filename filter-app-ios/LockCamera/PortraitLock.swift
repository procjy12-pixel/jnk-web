import SwiftUI
import UIKit

/// 잠금화면 카메라는 시스템이 화면을 가로로 눕혀 버린다 (앱처럼 세로 고정이 안 됨).
/// 그러면 세로용 배치가 낮은 높이에 눌려 미리보기가 거의 안 보이므로,
/// 가로로 눕혀지면 화면 전체를 다시 세로(폰에 붙은 방향)로 돌려 그린다. 아이콘 회전은 원래대로 카메라가 한다.
struct PortraitLock: ViewModifier {
    @State private var io: UIInterfaceOrientation = .portrait

    func body(content: Content) -> some View {
        GeometryReader { g in
            let land = g.size.width > g.size.height
            let w = land ? g.size.height : g.size.width
            let h = land ? g.size.width : g.size.height
            content
                // 눕혀진 동안은 시스템 안전 영역이 옆에 있으므로 위아래 여백을 직접 둔다
                .padding(.top, land ? 54 : 0).padding(.bottom, land ? 30 : 0)
                .frame(width: w, height: h)
                // 인터페이스 landscapeLeft = 폰을 시계 방향으로 돌린 것 → 화면을 시계 방향으로 돌려 폰에 붙임
                .rotationEffect(.degrees(land ? (io == .landscapeRight ? -90 : 90) : 0))
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .ignoresSafeArea()
        .background(OrientationProbe { io = $0 })
    }
}

/// 지금 화면(씬)이 어느 쪽으로 눕혀졌나
private struct OrientationProbe: UIViewRepresentable {
    let changed: (UIInterfaceOrientation) -> Void
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.changed = changed; return v }
    func updateUIView(_ v: Probe, context: Context) { v.changed = changed }

    final class Probe: UIView {
        var changed: ((UIInterfaceOrientation) -> Void)?
        override func layoutSubviews() {
            super.layoutSubviews()
            if let o = window?.windowScene?.effectiveGeometry.interfaceOrientation {
                DispatchQueue.main.async { self.changed?(o) }
            }
        }
    }
}
