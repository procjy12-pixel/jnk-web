#if canImport(UIKit)
import CoreImage
import Metal
import XCTest
@testable import FOFilter

/// Core Image 파이프라인 테스트 (시뮬레이터에서 GPU 로)
final class RenderTests: XCTestCase {
    private let r = Renderer.shared

    private func solid(_ c: CIColor, _ w: CGFloat, _ h: CGFloat) -> CIImage {
        CIImage(color: c).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    }

    /// 화면 기준 위쪽 절반 빨강, 아래쪽 절반 파랑 (Core Image 는 y 가 위로 커짐)
    private func topRedBottomBlue(_ w: CGFloat = 40, _ h: CGFloat = 60) -> CIImage {
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: h / 2, width: w, height: h / 2))
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: w, height: h / 2))
        return red.composited(over: blue)
    }

    private func mean(_ px: [UInt8]) -> SIMD3<Double> {
        var s = SIMD3<Double>(0, 0, 0)
        let n = px.count / 4
        for i in 0..<n { s += SIMD3(Double(px[i * 4]), Double(px[i * 4 + 1]), Double(px[i * 4 + 2])) }
        return s / Double(max(n, 1))
    }

    /// LUT 데이터 순서와 색공간(sRGB)이 맞는지: GPU 결과 = Lut3D.sample
    func testCubeMatchesCpuSample() {
        let lut = Look.cinemaYellow.bake()
        let g = PreparedGrade(lut: lut, grain: 0, vignette: 0)
        for c in [SIMD3<Float>(0.5, 0.5, 0.5), SIMD3(0.8, 0.3, 0.2), SIMD3(0.2, 0.4, 0.9)] {
            let img = solid(CIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1, colorSpace: r.srgb)!, 8, 8)
            let got = mean(r.rgbaPixels(r.apply(img, g)))
            let want = lut.sample(c.x, c.y, c.z) * 255
            XCTAssertEqual(got.x, Double(want.x), accuracy: 3, "\(c)")
            XCTAssertEqual(got.y, Double(want.y), accuracy: 3, "\(c)")
            XCTAssertEqual(got.z, Double(want.z), accuracy: 3, "\(c)")
        }
    }

    /// 세로 사진에 가로 프레임, 위쪽 끝(cy=0) → 위쪽(빨강)만 남아야 함
    func testCropTakesTopWhenCyIsZero() {
        var s = Settings()
        s.frame = .wide; s.frameFlip = true; s.cropY = 0
        let out = r.crop(topRedBottomBlue(), s)
        XCTAssertEqual(out.extent.origin, .zero)
        XCTAssertEqual(out.extent.width, 40)
        XCTAssertEqual(out.extent.height, 23)
        let m = mean(r.rgbaPixels(out))
        XCTAssertGreaterThan(m.x, 240); XCTAssertLessThan(m.z, 15)
        s.cropY = 1
        let bottom = mean(r.rgbaPixels(r.crop(topRedBottomBlue(), s)))
        XCTAssertGreaterThan(bottom.z, 240)
    }

    func testVignetteDarkensCornersOnly() {
        let img = solid(CIColor(red: 0.6, green: 0.6, blue: 0.6), 200, 200)
        let out = r.apply(img, PreparedGrade(lut: nil, grain: 0, vignette: 1))
        let center = mean(r.rgbaPixels(out.cropped(to: CGRect(x: 95, y: 95, width: 10, height: 10))))
        let corner = mean(r.rgbaPixels(out.cropped(to: CGRect(x: 0, y: 0, width: 10, height: 10))))
        let before = mean(r.rgbaPixels(img))
        XCTAssertEqual(center.x, before.x, accuracy: 2)
        XCTAssertLessThan(corner.x, before.x * 0.7)
        XCTAssertEqual(out.extent, img.extent)
    }

    func testHalationGlowsRedAroundHighlightsOnly() {
        // 어두운 바탕 가운데 흰 네모: 네모 바로 바깥은 붉게 밝아지고, 먼 구석은 그대로
        let dark = solid(CIColor(red: 0.05, green: 0.05, blue: 0.05), 400, 400)
        let white = solid(CIColor(red: 1, green: 1, blue: 1), 80, 80).transformed(by: CGAffineTransform(translationX: 160, y: 160))
        let img = white.composited(over: dark)
        let out = r.apply(img, PreparedGrade(lut: nil, grain: 0, vignette: 0, halation: 1))
        let near = CGRect(x: 244, y: 195, width: 4, height: 10)
        let far = CGRect(x: 0, y: 0, width: 10, height: 10)
        let nearAfter = mean(r.rgbaPixels(out.cropped(to: near))), nearBefore = mean(r.rgbaPixels(img.cropped(to: near)))
        let farAfter = mean(r.rgbaPixels(out.cropped(to: far))), farBefore = mean(r.rgbaPixels(img.cropped(to: far)))
        XCTAssertGreaterThan(nearAfter.x, nearBefore.x + 15, "가까운 곳 \(nearBefore) → \(nearAfter)")
        XCTAssertGreaterThan(nearAfter.x, nearAfter.z + 15, "붉은빛이어야 함 \(nearAfter)")
        XCTAssertEqual(farAfter.x, farBefore.x, accuracy: 2)
        XCTAssertEqual(out.extent, img.extent)
        // 0 이면 아무것도 안 바뀜
        let off = mean(r.rgbaPixels(r.apply(img, PreparedGrade(lut: nil, grain: 0, vignette: 0)).cropped(to: near)))
        XCTAssertEqual(off.x, nearBefore.x, accuracy: 1)
    }

    func testOldSavedSettingsStillLoad() throws {
        // 할레이션이 생기기 전에 저장된 설정 (halation 키 없음)
        let old = #"{"lutName":"틸앤오렌지","intensity":0.8,"grain":0.2,"vignette":0.3,"adjust":{},"frame":"ORIGINAL","frameFlip":false,"cropX":0.5,"cropY":0.5}"#
        var s = Settings(); s.halation = 0.4; s.grain = 0.2
        let round = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(round, s)
        if let d = try? JSONDecoder().decode(Settings.self, from: Data(old.utf8)) {
            XCTAssertEqual(d.halation, 0); XCTAssertEqual(d.grain, 0.2)
        }
    }

    func testColorMatchPatchSplitsOnlyInsideCenterBox() {
        let img = solid(CIColor(red: 0.5, green: 0.5, blue: 0.5), 400, 600)
        let center = CGRect(x: 190, y: 290, width: 20, height: 20), corner = CGRect(x: 0, y: 0, width: 20, height: 20)
        let before = mean(r.rgbaPixels(img.cropped(to: center)))
        // 맞았을 때: 색 치우침 없음 (네모는 살짝 밝기만)
        let hit = mean(r.rgbaPixels(r.colorMatchPatch(img, error: 0).cropped(to: center)))
        XCTAssertEqual(hit.x, hit.z, accuracy: 2)
        XCTAssertGreaterThanOrEqual(hit.x, before.x)
        // 따뜻하게 치우침: 네모 안은 붉은 쪽, 차갑게 치우침: 파란 쪽
        let warm = r.colorMatchPatch(img, error: 0.8), cool = r.colorMatchPatch(img, error: -0.8)
        let w = mean(r.rgbaPixels(warm.cropped(to: center))), c = mean(r.rgbaPixels(cool.cropped(to: center)))
        XCTAssertGreaterThan(w.x, w.z + 10, "\(w)")
        XCTAssertGreaterThan(c.z, c.x + 10, "\(c)")
        // 네모 밖은 그대로, 크기도 그대로
        let far = mean(r.rgbaPixels(warm.cropped(to: corner)))
        XCTAssertEqual(far.x, before.x, accuracy: 1); XCTAssertEqual(far.z, before.z, accuracy: 1)
        XCTAssertEqual(warm.extent, img.extent)
    }

    func testGrainKeepsMeanAddsNoise() {
        let img = solid(CIColor(red: 0.5, green: 0.5, blue: 0.5), 120, 120)
        let px = r.rgbaPixels(r.apply(img, PreparedGrade(lut: nil, grain: 1, vignette: 0)))
        let m = mean(px)
        let before = mean(r.rgbaPixels(img))
        var varSum = 0.0
        for i in 0..<(px.count / 4) { let d = Double(px[i * 4]) - m.x; varSum += d * d }
        let sd = sqrt(varSum / Double(px.count / 4))
        XCTAssertEqual(m.x, before.x, accuracy: 3, "평균 \(m) / 원래 \(before) / 표준편차 \(sd)")
        XCTAssertGreaterThan(sd, 2, "평균 \(m) / 원래 \(before)")
        XCTAssertLessThan(sd, 20)
    }

    func testWatermarkDrawsInside() {
        var wm = Watermark()
        wm.enabled = true; wm.text = "FOFilter"; wm.u = 0.5; wm.v = 0.5; wm.size = 0.15
        let img = solid(CIColor(red: 0, green: 0, blue: 0), 400, 300)
        let out = WatermarkRenderer.composite(wm, over: img)
        XCTAssertEqual(out.extent, img.extent)
        XCTAssertGreaterThan(mean(r.rgbaPixels(out, maxSide: 400)).x, 3)
        for f in WmFont.allCases { XCTAssertNotEqual(WatermarkRenderer.font(f, size: 20).familyName, UIFont.systemFont(ofSize: 20).familyName, f.file) }
    }

    func testProcessOutputSizeMatchesFrame() {
        var s = Settings()
        s.frame = .square
        let out = r.process(solid(CIColor(red: 0.3, green: 0.3, blue: 0.3), 300, 400), settings: s, grade: .none, watermark: nil)
        XCTAssertEqual(out.extent.size, CGSize(width: 300, height: 300))
    }

    /// 미리보기(Metal 텍스처)가 뒤집히지 않는지: 텍스처 첫 줄 = 사진 위쪽(빨강)
    func testPreviewIsNotFlipped() throws {
        let device = try XCTUnwrap(r.device)
        let queue = try XCTUnwrap(r.queue)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 40, height: 60, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        desc.storageMode = .shared
        let tex = try XCTUnwrap(device.makeTexture(descriptor: desc))
        let cb = try XCTUnwrap(queue.makeCommandBuffer())
        let rect = r.renderFit(topRedBottomBlue(), size: CGSize(width: 40, height: 60), commandBuffer: cb, pixelFormat: .bgra8Unorm) { tex }
        cb.commit()
        cb.waitUntilCompleted()
        XCTAssertEqual(rect, CGRect(x: 0, y: 0, width: 40, height: 60))
        var row = [UInt8](repeating: 0, count: 40 * 4)
        tex.getBytes(&row, bytesPerRow: 40 * 4, from: MTLRegionMake2D(0, 2, 40, 1), mipmapLevel: 0)
        // BGRA: 위쪽 줄은 빨강
        XCTAssertGreaterThan(row[2], 200, "위쪽이 빨강이어야 함 (BGRA \(Array(row[0..<4])))")
        XCTAssertLessThan(row[0], 60)
    }

    /// 미리보기 모서리를 둥글게: 귀퉁이만 검정, 변 가운데와 한가운데는 사진 그대로
    func testPreviewRoundsCorners() throws {
        let device = try XCTUnwrap(r.device)
        let queue = try XCTUnwrap(r.queue)
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 40, height: 60, mipmapped: false)
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        desc.storageMode = .shared
        let tex = try XCTUnwrap(device.makeTexture(descriptor: desc))
        let cb = try XCTUnwrap(queue.makeCommandBuffer())
        r.renderFit(solid(CIColor(red: 1, green: 0, blue: 0), 40, 60), size: CGSize(width: 40, height: 60),
                    commandBuffer: cb, pixelFormat: .bgra8Unorm, cornerRadius: 12) { tex }
        cb.commit()
        cb.waitUntilCompleted()
        func red(_ x: Int, _ y: Int) -> UInt8 {
            var px = [UInt8](repeating: 0, count: 4)
            tex.getBytes(&px, bytesPerRow: 4, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
            return px[2]
        }
        for (x, y) in [(0, 0), (39, 0), (0, 59), (39, 59)] { XCTAssertLessThan(red(x, y), 40, "귀퉁이 (\(x), \(y))") }
        for (x, y) in [(20, 0), (0, 30), (20, 30), (39, 30), (20, 59)] { XCTAssertGreaterThan(red(x, y), 200, "안쪽 (\(x), \(y))") }
    }

    /// 카메라 화면 조절: 그레인·비네팅은 굽지 않고 바로, 강도는 끄는 동안 여러 번 바뀌어도 마지막 값으로 구워짐
    @MainActor
    func testCameraLookSlidersReachGrade() async throws {
        let saved = SettingsStore.shared.current
        defer { SettingsStore.shared.current = saved }
        let app = AppModel()
        app.load()

        func baked() -> Data? { PreparedGrade.make(settings: app.settings, base: app.entry(app.settings.lutKey)?.lut).cubeData }
        func settle(_ want: Data?, _ what: String) async throws {
            for _ in 0..<200 where app.grade.cubeData != want { try await Task.sleep(nanoseconds: 25_000_000) }
            XCTAssertEqual(app.grade.cubeData, want, what)
        }

        for _ in 0..<200 where !app.loaded { try await Task.sleep(nanoseconds: 25_000_000) }
        var s = Settings()
        s.lutKey = Look.tealOrange.key
        app.settings = s
        let cube = baked()
        XCTAssertNotNil(cube)
        try await settle(cube, "처음 LUT")

        app.settings.grain = 0.37
        app.settings.vignette = 0.6
        XCTAssertEqual(app.grade.grain, 0.37)
        XCTAssertEqual(app.grade.vignette, 0.6)
        XCTAssertEqual(app.grade.cubeData, cube, "그레인·비네팅만 바꾸면 LUT 는 그대로")

        for i in 1...20 { app.settings.intensity = 1 - Float(i) * 0.02 }
        let dimmed = baked()
        XCTAssertNotEqual(dimmed, cube)
        try await settle(dimmed, "강도 60%")
        XCTAssertEqual(app.grade.grain, 0.37)
    }

    func testAssistHistogramAndOverlays() {
        // 검정 절반 · 흰색 절반 → 양 끝 칸만
        var px = [UInt8]()
        for i in 0..<100 { let v: UInt8 = i < 50 ? 0 : 255; px += [v, v, v, 255] }
        let h = Assist.histogram(rgba: px, bins: 8)
        XCTAssertEqual(h.first, 1); XCTAssertEqual(h.last, 1); XCTAssertEqual(h[3], 0)
        XCTAssertEqual(Assist.histogram(rgba: [], bins: 8), [Float](repeating: 0, count: 8))
        // 제브라: 흰 화면엔 빗금이 생겨 어두운 픽셀이 섞이고, 중간 회색은 그대로. 크기는 안 바뀜
        let r = Renderer.shared
        let rect = CGRect(x: 0, y: 0, width: 200, height: 120)
        let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: rect)
        let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: rect)
        let zw = r.zebra(white, phase: 0), zg = r.zebra(gray, phase: 0)
        XCTAssertEqual(zw.extent, rect)
        let pw = r.rgbaPixels(zw, maxSide: 200), pg = r.rgbaPixels(zg, maxSide: 200)
        XCTAssertTrue(stride(from: 0, to: pw.count, by: 4).contains { pw[$0] < 60 })
        XCTAssertTrue(stride(from: 0, to: pw.count, by: 4).contains { pw[$0] > 200 })
        XCTAssertFalse(stride(from: 0, to: pg.count, by: 4).contains { pg[$0] < 100 || pg[$0] > 220 })
        // 피킹: 밋밋한 화면은 그대로, 경계가 있으면 빨간 선
        let flat = r.rgbaPixels(r.peaking(gray), maxSide: 200)
        XCTAssertFalse(stride(from: 0, to: flat.count, by: 4).contains { Int(flat[$0]) - Int(flat[$0 + 1]) > 40 })
        let half = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 100, height: 120)).composited(over: white)
        let pk = r.peaking(half)
        XCTAssertEqual(pk.extent, rect)
        let pe = r.rgbaPixels(pk, maxSide: 200)
        XCTAssertTrue(stride(from: 0, to: pe.count, by: 4).contains { Int(pe[$0]) - Int(pe[$0 + 1]) > 100 })
    }

    /// 가로로 들면 미리보기도 가로로 세워 만든다: 되돌리면 원래 크기, 보이는 네모는 프레임 안
    func testLandscapePreviewRoundTrip() {
        let fs = CGSize(width: 300, height: 400)
        let img = CIImage(color: .red).cropped(to: CGRect(origin: .zero, size: fs))
        for o in [UIDeviceOrientation.portrait, .landscapeLeft, .landscapeRight] {
            let up = CameraController.upright(img, o)
            XCTAssertEqual(CameraController.unturn(up, o).extent, img.extent, "\(o.rawValue)")
            var s = Settings(); s.frame = .scope; s.cropX = 0; s.cropY = 0
            let r = CameraController.visibleRect(frame: fs, settings: s, orientation: o)
            XCTAssertGreaterThanOrEqual(r.minX, -0.001); XCTAssertGreaterThanOrEqual(r.minY, -0.001)
            XCTAssertLessThanOrEqual(r.maxX, 1.001); XCTAssertLessThanOrEqual(r.maxY, 1.001)
            // 스코프는 긴 변 기준 2.39:1 → 세로 프레임에선 세로로 긴 띠
            XCTAssertEqual((r.height * fs.height) / (r.width * fs.width), 2.39, accuracy: 0.02)
        }
        // 세로일 땐 예전 계산(cropBox)과 같다
        var s = Settings(); s.frame = .square; s.cropY = 0
        let r = CameraController.visibleRect(frame: fs, settings: s, orientation: .portrait)
        XCTAssertEqual(r.minY, 0, accuracy: 0.001); XCTAssertEqual(r.height, 0.75, accuracy: 0.001)
        // 가로로 들고 cropX=0(세운 사진의 왼쪽)은 세로 프레임에선 위나 아래 끝
        var t = Settings(); t.frame = .square; t.cropX = 0
        let l = CameraController.visibleRect(frame: fs, settings: t, orientation: .landscapeLeft)
        XCTAssertTrue(abs(l.minY) < 0.001 || abs(l.maxY - 1) < 0.001, "\(l)")
    }

    /// 뷰티: 예전 설정은 꺼진 채로 읽고, 얼굴이 없으면 그대로, 모양 바꾸기만 PRO
    func testBeauty() throws {
        let old = try JSONDecoder().decode(Settings.self, from: Data(#"{"lutName":"x"}"#.utf8))
        XCTAssertFalse(old.beauty.active)
        let flat = CIImage(color: CIColor(red: 0.5, green: 0.4, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 120, height: 160))
        let out = Renderer.shared.beauty(flat, Beauty(smooth: 1, tone: 1, slim: 1, eyes: 1), live: false)
        XCTAssertEqual(out.extent, flat.extent)
        var s = Settings(); s.lutKey = Look.original.key; s.beauty.smooth = 1; s.beauty.tone = 1
        XCTAssertTrue(Pro.reasons(settings: s).isEmpty)
        s.beauty.slim = 0.5; s.beauty.eyes = 0.5
        XCTAssertEqual(Pro.reasons(settings: s), ["갸름하게", "눈 크게"])
        XCTAssertFalse(Pro.freeOnly(s).beauty.reshapes)
        XCTAssertEqual(Pro.freeOnly(s).beauty.smooth, 1)
    }

    /// 시험 기간엔 전부 무료 (출시 전에 Store.everythingFree 를 false 로)
    @MainActor func testFreeForNow() {
        XCTAssertEqual(Store.freeShots, 5)
        if Store.everythingFree { XCTAssertTrue(Store.shared.isPro) }
    }

    func testOrientationHysteresis() {
        XCTAssertTrue(CameraController.decisive(x: -1, y: 0))      // 가로로 확실히
        XCTAssertTrue(CameraController.decisive(x: 0, y: -1))      // 세로로 확실히
        XCTAssertFalse(CameraController.decisive(x: -0.7, y: -0.7)) // 45도 · 그대로 둠
        XCTAssertFalse(CameraController.decisive(x: -0.6, y: -0.75))
        XCTAssertFalse(CameraController.decisive(x: 0.1, y: 0.1))  // 거의 평평
    }

    func testFilmPackLooksStayInRange() {
        // 새 룩은 모두 0...1 안 · 서로 다른 색 · 흑백은 무채색
        let probes: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(1, 1, 1), SIMD3(0.8, 0.55, 0.4), SIMD3(0.2, 0.5, 0.8), SIMD3(0.3, 0.7, 0.3)]
        let film = Look.allCases.filter { $0.category == .film }
        XCTAssertEqual(film.count, 8)
        var outs = Set<String>()
        for l in film {
            for p in probes {
                let c = Looks.color(l, p.x, p.y, p.z)
                for v in [c.x, c.y, c.z] { XCTAssertTrue(v >= -0.001 && v <= 1.001, "\(l) \(p) → \(c)") }
            }
            let skin = Looks.color(l, 0.8, 0.55, 0.4)
            outs.insert(String(format: "%.3f %.3f %.3f", skin.x, skin.y, skin.z))
        }
        XCTAssertEqual(outs.count, film.count)
        let m = Looks.color(.hiconMono, 0.8, 0.3, 0.2)
        XCTAssertEqual(m.x, m.y); XCTAssertEqual(m.y, m.z)
        XCTAssertTrue(Set(Look.allCases.map(\.key)).count == Look.allCases.count)
    }

    func testProGating() {
        var s = Settings()
        s.lutKey = Look.tealOrange.key
        XCTAssertTrue(Pro.reasons(settings: s).isEmpty)
        s.lutKey = Look.warm400.key; s.lutName = Look.warm400.label
        s.halation = 0.3; s.dateStamp = true
        XCTAssertEqual(Pro.reasons(settings: s).count, 3)
        XCTAssertFalse(Pro.lockedLut("file:my.cube"))
        XCTAssertTrue(Pro.lockedLut("preset:leica/leica_teal"))
        XCTAssertFalse(Pro.lockedLut("preset:leica/leica_classic"))
        let f = Pro.freeOnly(s)
        XCTAssertTrue(Pro.reasons(settings: f).isEmpty)
        var v = VideoSpec(); XCTAssertTrue(Pro.reasons(video: v).isEmpty)
        v.res = .uhd; v.fps = 60; v.codec = .hevc; v.quality = .high
        XCTAssertEqual(Pro.reasons(video: v).count, 4)
        // 예전에 저장한 설정(날짜 스탬프 없음)도 읽힘
        let old = try! JSONDecoder().decode(Settings.self, from: Data(#"{"lutName":"원본","intensity":1}"#.utf8))
        XCTAssertFalse(old.dateStamp)
    }

    func testDateStampDrawsOrangeBottomRight() {
        let r = Renderer.shared
        let rect = CGRect(x: 0, y: 0, width: 400, height: 300)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: rect)
        let out = r.dateStamp(black, date: Date(timeIntervalSince1970: 1_763_900_000))
        XCTAssertEqual(out.extent, rect)
        XCTAssertEqual(Renderer.stampText(Date(timeIntervalSince1970: 1_763_900_000)).count, 9)
        let px = r.rgbaPixels(out, maxSide: 400)
        let w = 400
        func orange(_ x: Int, _ y: Int) -> Bool { let i = (y * w + x) * 4; return px[i] > 150 && px[i + 2] < 120 }
        // 오른쪽 아래 1/3 에는 주황 글자가, 왼쪽 위엔 없음 (비트맵은 위가 0)
        var br = false, tl = false
        for y in 0..<300 { for x in 0..<400 where orange(x, y) { if x > 260 && y > 200 { br = true }; if x < 140 && y < 100 { tl = true } } }
        XCTAssertTrue(br); XCTAssertFalse(tl)
    }

    func testManualSteps() {
        // 영상 30프레임이면 1/30 보다 긴 셔터는 눈금에 없음
        let v = Manual.shutters(shortest: 1.0 / 8000, longest: 1.0 / 30)
        XCTAssertEqual(v.first ?? 0, 1.0 / 30, accuracy: 1e-9)
        XCTAssertEqual(v.last ?? 0, 1.0 / 8000, accuracy: 1e-9)
        XCTAssertEqual(Manual.shutterLabel(1.0 / 60), "1/60")
        XCTAssertEqual(Manual.isos(min: 50, max: 800).first, 50)
        XCTAssertEqual(Manual.isos(min: 50, max: 800).last, 800)
        XCTAssertEqual(Manual.isos(min: 33, max: 34), [33])
        // 1/55 는 1/60 에 더 가깝고(로그), 5640K 는 5600K
        XCTAssertEqual(v[Manual.nearest(v, 1.0 / 55)], 1.0 / 60, accuracy: 1e-9)
        XCTAssertEqual(Manual.kelvins[Manual.nearest(Manual.kelvins, 5640)], 5600)
    }

    func testVideoSpecBitrateAndOldSavedValue() throws {
        var v = VideoSpec()
        // 기본값은 전과 같은 1080p 30 H.264 · 약 17 Mbps
        XCTAssertEqual(v.bitrate(width: 1920, height: 1080), 1920 * 1080 * 8, accuracy: 300_000)
        XCTAssertEqual(v.mbps, 17)
        v.codec = .hevc
        XCTAssertLessThan(v.bitrate(width: 1920, height: 1080), 1920 * 1080 * 8)
        v.codec = .h264; v.res = .uhd; v.fps = 60; v.quality = .high
        XCTAssertGreaterThan(v.mbps, 200)
        // 값이 빠진 옛 저장본도 읽힘
        let old = try JSONDecoder().decode(VideoSpec.self, from: Data(#"{"res":"4K","fps":24,"codec":"HEVC","quality":"LOW","stabilize":true}"#.utf8))
        XCTAssertEqual(old.res, .uhd); XCTAssertEqual(old.fps, 24); XCTAssertTrue(old.stabilize)
    }

    /// 아이폰 듀오 큰 화면: 화면이 폰과 같이 가로로 돌면 아이콘 · 미리보기는 「세로」로 본다
    func testDuoInterfaceRelative() {
        let face = CameraController.deviceEquivalent(.landscapeLeft)   // 화면 가로-왼쪽 = 기기 가로-오른쪽
        XCTAssertEqual(face, .landscapeRight)
        XCTAssertEqual(CameraController.relative(.landscapeRight, to: face), .portrait)
        XCTAssertEqual(CameraController.relative(.portrait, to: face), .landscapeLeft)
        XCTAssertEqual(CameraController.relative(.landscapeLeft, to: .portrait), .landscapeLeft)
        // 점 되돌리기: 네 번 돌리면 제자리, 한 번 돌린 왼쪽 위(0,0)는 세로 화면의 오른쪽 위(1,0)
        // 미리보기 각도 → 화면이 몸통 기준으로 돈 횟수 (보통 폰 세로 90 → 0, 화면 가로-오른쪽 0 → 1, 듀오 접은 화면 180 → 3)
        XCTAssertEqual(CameraController.faceQuarter(previewAngle: 90), 0)
        XCTAssertEqual(CameraController.faceQuarter(previewAngle: 0), 1)
        XCTAssertEqual(CameraController.faceQuarter(previewAngle: 180), 3)
        XCTAssertEqual(CameraController.faceQuarter(previewAngle: 270), 2)
        XCTAssertEqual(CameraController.fromQuarter(CameraController.faceQuarter(previewAngle: 0)), CameraController.deviceEquivalent(.landscapeRight))
        let p = CGPoint(x: 0.2, y: 0.7)
        XCTAssertEqual(CameraController.unrotatePoint(p, quarters: 4), p)
        XCTAssertEqual(CameraController.unrotatePoint(.zero, quarters: 1), CGPoint(x: 1, y: 0))
    }
}
#endif
