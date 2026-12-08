import SwiftUI
import UIKit

/// 잠금화면 카메라는 시스템이 화면을 가로로 눕혀 버린다 (앱처럼 세로 고정이 안 됨).
/// 그러면 세로용 배치가 낮은 높이에 눌려 미리보기가 거의 안 보이므로,
/// 가로로 눕혀지면 화면 전체를 다시 세로(폰에 붙은 방향)로 돌려 그린다. 아이콘 회전은 원래대로 카메라가 한다.
/// 아이폰 듀오를 펼친 큰 화면(ScreenShape.rotates)은 앱처럼 돌아간 그대로 그린다 (2026-12-09).
/// 되돌려 돌린 만큼은 lockTurn 으로 카메라에 알려 미리보기 · 아이콘을 맞춘다.
struct PortraitLock: ViewModifier {
    @State private var io: UIInterfaceOrientation = .portrait
    @State private var big = false

    func body(content: Content) -> some View {
        GeometryReader { g in
            let land = !big && g.size.width > g.size.height
            let w = land ? g.size.height : g.size.width
            let h = land ? g.size.width : g.size.height
            content
                .environment(\.lockTurn, land ? CameraController.quarter(CameraController.deviceEquivalent(io)) : 0)
                // 눕혀진 동안은 시스템 안전 영역이 옆에 있으므로 위아래 여백을 직접 둔다
                .padding(.top, land ? 54 : 0).padding(.bottom, land ? 30 : 0)
                .frame(width: w, height: h)
                // 인터페이스 landscapeLeft = 폰을 시계 방향으로 돌린 것 → 화면을 시계 방향으로 돌려 폰에 붙임
                .rotationEffect(.degrees(land ? (io == .landscapeRight ? -90 : 90) : 0))
                .position(x: g.size.width / 2, y: g.size.height / 2)
        }
        .ignoresSafeArea()
        .background(OrientationProbe { io = $0; big = $1 })
    }
}

/// 지금 화면(씬)이 어느 쪽으로 눕혀졌나
private struct OrientationProbe: UIViewRepresentable {
    let changed: (UIInterfaceOrientation, Bool) -> Void
    func makeUIView(context: Context) -> Probe { let v = Probe(); v.changed = changed; return v }
    func updateUIView(_ v: Probe, context: Context) { v.changed = changed }

    final class Probe: UIView {
        var changed: ((UIInterfaceOrientation, Bool) -> Void)?
        override func layoutSubviews() {
            super.layoutSubviews()
            if let scene = window?.windowScene {
                let o = scene.effectiveGeometry.interfaceOrientation
                let b = ScreenShape.rotates(scene.screen.bounds.size)
                DispatchQueue.main.async { self.changed?(o, b) }
            }
        }
    }
}
