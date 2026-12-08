import LockedCameraCapture
import SwiftUI

@main
struct FOFilterApp: App {
    @UIApplicationDelegateAdaptor(OrientationDelegate.self) private var orientationDelegate
    @StateObject private var app = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            CameraView()
                .environmentObject(app)
                .preferredColorScheme(.dark)
                .tint(accent)
                // 잠금화면 카메라에서 "앱 열기" 로 열려도 그냥 카메라로
                .onContinueUserActivity(CameraLockMode.openActivity) { _ in importLockCaptures() }
                .task { importLockCaptures() }
                .onChange(of: phase) { p in if p == .active { importLockCaptures() } }
        }
    }

    /// 잠금화면 카메라로 찍어 둔 사진을 사진 앱으로 옮김 (잠금화면에서 사진 앱 저장이 안 됐던 것만 · 권한이 없었을 때 등)
    private func importLockCaptures() {
        guard #available(iOS 18.0, *) else { return }
        Task {
            let n = await LockCaptureImporter.importAll()
            if n > 0 { app.notice = "잠금화면에서 찍은 사진 \(n)장을 사진 앱에 저장했어요" }
        }
    }
}

@available(iOS 18.0, *)
enum LockCaptureImporter {
    @MainActor private static var running = false

    @MainActor
    static func importAll() async -> Int {
        guard !running else { return 0 }
        running = true
        defer { running = false }
        var count = 0
        for dir in LockedCameraCaptureManager.shared.sessionContentURLs {
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            var allSaved = true
            for f in files where ["jpg", "jpeg", "heic"].contains(f.pathExtension.lowercased()) {
                do {
                    try await PhotoSaver.save(imageData: try Data(contentsOf: f))
                    try? FileManager.default.removeItem(at: f)
                    count += 1
                } catch {
                    allSaved = false   // 권한이 없으면 남겨 두었다가 다음에 다시
                }
            }
            if allSaved { try? await LockedCameraCaptureManager.shared.invalidateSessionContent(at: dir) }
        }
        return count
    }
}

/// 보통 폰은 세로 고정, 아이폰 듀오를 펼친 큰 화면은 손에 쥔 방향대로 (거꾸로만 빼고)
final class OrientationDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        let size = (window?.windowScene?.screen ?? UIScreen.main).bounds.size
        return ScreenShape.rotates(size) ? .allButUpsideDown : .portrait
    }
}
