import AVFoundation
import PhotosUI
import SwiftUI

let accent = Color(red: 0.91, green: 0.45, blue: 0.23)   // #E8743B (안드로이드판과 같은 주황)

/// 첫 화면: LUT 를 입힌 실시간 카메라.
/// 위에서부터: 모서리 버튼 둘 → 둥근 미리보기 → 서랍(프레임 · 손잡이 · 강도) → 노출 눈금자 → 셔터 줄
struct CameraView: View {
    @EnvironmentObject var app: AppModel
    @StateObject private var cam = CameraController()
    @ObservedObject private var store = Store.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    /// 잠금화면 카메라로 열렸으면 (앨범·편집·영상 없이 촬영만)
    let lock: CameraLockMode?

    init(lock: CameraLockMode? = nil) { self.lock = lock }
    @State private var editor: EditorItem?
    @State private var pick: PhotosPickerItem?
    @State private var pinching = false
    @State private var zoomDragging = false
    @State private var focusPoint: CGPoint?
    @State private var loadingPick = false
    /// 서랍(필터 · 효과 · 보정)을 열어 뒀는지. 다음에 켜도 그대로
    @AppStorage("camera.drawerOpen") private var drawerOpen = false
    @State private var drawerTab: DrawerTab = .filter
    /// 눈금자로 만지고 있는 수동 값 (없으면 눈금자는 EV · 색온도)
    @State private var manual: ManualParam?

    private enum ManualParam { case shutter, iso, wb, tint, focus }

    private enum DrawerTab: String, CaseIterable { case filter = "필터", effect = "효과", adjust = "보정" }

    var body: some View {
        ZStack {
            camera
            // 편집 화면은 카메라 위에 그대로 덮음. fullScreenCover 로 띄우면 안전 영역이 무시돼
            // 닫기·저장이 상태바에, 탭 줄이 홈 표시줄에 겹쳤음
            if let item = editor {
                EditorView(item: item) { editor = nil; cam.resume() }
                    .id(item.id)
                    .transition(.move(edge: .bottom))
                    .zIndex(1)
            }
        }
        .animation(.easeOut(duration: 0.25), value: editor?.id)
        .sheet(isPresented: Binding(get: { store.paywallReason != nil }, set: { if !$0 { store.paywallReason = nil } })) {
            PaywallView(reason: store.paywallReason ?? "").preferredColorScheme(.dark)
        }
        .onAppear {
            if lock == nil { store.start() }
            // 무료면 촬영 보조(피킹 · 제브라 · 히스토그램)는 끔 (구독이 끝났을 때 포함)
            if !isPro { cam.assist = Assist() }
            // PRO 기능으로 찍으려 하면 결제 화면 (잠금화면에선 앱이 이미 무료 설정만 넘겨 줌)
            cam.gate = { [store] in
                guard lock == nil, !store.isPro else { return true }
                return store.allow(proReasons)
            }
            app.load()
            cam.onSaved = { s in app.pushRecent(s) }
            if let lock { cam.saveImage = lock.save }
            cam.update(settings: app.settings, grade: app.grade, watermark: app.watermark)
            cam.start()
            #if targetEnvironment(simulator)
            // 스토어 스크린샷용: 실행 환경변수로 필터 · 서랍 · 색 맞추기 상태를 정해 둠
            let env = ProcessInfo.processInfo.environment
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if let j = env["SHOT_SETTINGS"]?.data(using: .utf8),
                   let v = try? JSONDecoder().decode(Settings.self, from: j) { app.settings = v }
                if let t = env["SHOT_TAB"], let tab = DrawerTab(rawValue: t) { drawerOpen = true; drawerTab = tab }
                else if env["SHOT_IMAGE"] != nil { drawerOpen = false }
                if env["SHOT_IMAGE"] != nil { cam.colorMatch = env["SHOT_MATCH"] != nil }
                if env["SHOT_PAYWALL"] != nil { store.paywallReason = env["SHOT_PAYWALL"] == "1" ? "" : env["SHOT_PAYWALL"] }
                if env["SHOT_ASSIST"] != nil { cam.assist = Assist(peaking: true, zebra: true, histogram: true) }
            }
            #endif
        }
        .onChange(of: store.isPro) { on in if !on && lock == nil { cam.assist = Assist() } }
        .onReceive(app.$grade) { g in cam.update(settings: app.settings, grade: g, watermark: app.watermark) }
        .onReceive(app.$watermark) { w in cam.update(settings: app.settings, grade: app.grade, watermark: w) }
        .onReceive(app.$settings) { s in cam.update(settings: s, grade: app.grade, watermark: app.watermark) }
        .onReceive(app.$notice) { n in if let n { cam.message = n; app.notice = nil } }
        .onChange(of: phase) { p in
            if p == .active && editor == nil { cam.resume() } else if p != .active { cam.pause() }
        }
        .onChange(of: pick) { item in
            guard let item else { return }
            loadingPick = true
            Task {
                let loaded = await EditorItem.load(item)
                loadingPick = false
                pick = nil
                if let loaded { cam.pause(); editor = loaded } else { cam.message = "불러오지 못했어요" }
            }
        }
    }

    private var camera: some View {
        VStack(spacing: 0) {
            topBar
            preview
            drawer
            if lock == nil || app.lockPro { manualRow }
            exposureRow
            bottomBar
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .top) { Toast(message: $cam.message).padding(.top, 60) }
        .accessibilityHidden(editor != nil)
    }

    // MARK: PRO

    private var isPro: Bool { lock != nil ? app.lockPro : store.isPro }

    /// 지금 PRO 기능을 쓰고 있는 것들 (미리보기는 되고, 찍을 때 구독이 필요)
    private var proReasons: [String] {
        var r = Pro.reasons(settings: app.settings, lutName: app.entry(app.settings.lutKey)?.name)
        if cam.manualExposure || cam.manualWB || cam.manualFocus { r.append("수동 카메라") }
        if cam.mode == .video { r += Pro.reasons(video: cam.video) }
        return r
    }

    // MARK: 위

    private var topBar: some View {
        HStack(spacing: 14) {
            if cam.mode == .photo {
                Button { cam.flash = cam.flash == .off ? .on : (cam.flash == .on ? .auto : .off) } label: {
                    Image(systemName: cam.flash == .off ? "bolt.slash" : (cam.flash == .on ? "bolt.fill" : "bolt.badge.automatic"))
                        .foregroundStyle(cam.flash == .off ? Color.white : accent)
                        .turned(cam.uiAngle)
                        .frame(width: 40, height: 40, alignment: .leading)
                }
                .accessibilityLabel("플래시")
            }
            if cam.mode == .photo {
                Button { cam.colorMatch.toggle() } label: {
                    Image(systemName: "rectangle.center.inset.filled")
                        .foregroundStyle(cam.colorMatch ? accent : Color.white)
                        .turned(cam.uiAngle)
                        .frame(width: 40, height: 40, alignment: .leading)
                }
                .accessibilityLabel("색 맞추기")
            }
            if cam.mode == .video { videoChips }
            Spacer()
            if lock == nil && !store.isPro {
                Button { store.paywallReason = "" } label: {
                    Text("PRO").font(.system(size: 12, weight: .heavy)).foregroundStyle(.black)
                        .padding(.horizontal, 8).frame(height: 22).background(Capsule().fill(accent))
                }
                .accessibilityLabel("시네모리 PRO")
            }
            if lock == nil {
                // 켜진 쪽이 밝게
                ForEach([CameraController.Mode.photo, .video], id: \.self) { m in
                    Button(m == .photo ? "사진" : "영상") { cam.setMode(m) }
                        .foregroundStyle(cam.mode == m ? Color.white : Color.white.opacity(0.4))
                        .frame(height: 40)
                }
                .disabled(cam.isRecording)
            } else {
                Label("잠금화면", systemImage: "lock.fill").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
            }
        }
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .frame(height: 40)
    }

    /// 영상 설정: 누를 때마다 다음 값으로. 녹화 중엔 잠김
    private var videoChips: some View {
        HStack(spacing: 5) {
            chip(cam.video.res.rawValue, label: "해상도") { cam.cycleResolution() }
            chip("\(cam.video.fps)", label: "프레임") { cam.cycleFps() }
            chip(cam.video.codec.rawValue, label: "코덱") { cam.video.codec = cam.video.codec == .h264 ? .hevc : .h264 }
            chip("\(cam.video.mbps)M", label: "비트레이트") {
                let all = VideoSpec.Quality.allCases
                cam.video.quality = all[((all.firstIndex(of: cam.video.quality) ?? 0) + 1) % all.count]
            }
            chip("STAB", on: cam.video.stabilize, label: "손떨림 보정") { cam.video.stabilize.toggle() }
        }
        .disabled(cam.isRecording)
        .opacity(cam.isRecording ? 0.45 : 1)
    }

    private func chip(_ text: String, on: Bool = false, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(on ? Color.black : Color.white)
                .padding(.horizontal, 7).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 7).fill(on ? accent : Color.white.opacity(0.12)))
        }
        .accessibilityLabel(label)
        .accessibilityValue(text)
    }

    // MARK: 미리보기

    private var preview: some View {
        GeometryReader { geo in
            ZStack {
                CameraPreview(camera: cam)
                if cam.authorized == false {
                    VStack(spacing: 12) {
                        Text("카메라 권한이 있어야 앱 카메라를 쓸 수 있어요").foregroundStyle(.white)
                        Button("설정 열기") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }
                            .buttonStyle(.borderedProminent).tint(accent)
                        Text("앨범에서 사진·영상을 불러와 편집할 수는 있어요").font(.footnote).foregroundStyle(.gray)
                    }
                }
                if cam.matchActive {
                    Text(cam.colorMatched ? "MATCHED" : "ALIGN COLORS")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(cam.colorMatched ? Color.black : Color.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(cam.colorMatched ? accent : Color.black.opacity(0.45)))
                        .turned(cam.uiAngle)
                        .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, abs(cam.uiAngle) == 90 ? 128 : 64)
                        .allowsHitTesting(false)
                }
                if let p = focusPoint {
                    RoundedRectangle(cornerRadius: 4).stroke(accent, lineWidth: 1.5).frame(width: 64, height: 64).position(p)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                MagnificationGesture()
                    .onChanged { v in cam.pinch(v, began: !pinching); pinching = true }
                    .onEnded { _ in pinching = false }
            )
            .simultaneousGesture(SpatialTapGesture().onEnded { e in focus(e.location, in: geo.size) })
            // 녹화 중엔 테두리가 빨갛게 (탈리 램프)
            .overlay {
                if cam.isRecording {
                    RoundedRectangle(cornerRadius: 3).strokeBorder(Color(red: 1, green: 0.1, blue: 0.1), lineWidth: 5)
                        .allowsHitTesting(false).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: cam.isRecording)
            .overlay(alignment: .top) {
                if lock == nil, !store.isPro, !proReasons.isEmpty {
                    Button { store.paywallReason = proReasons.joined(separator: " · ") } label: {
                        Label("PRO 미리보기 · 찍으려면 PRO", systemImage: "lock.open.fill")
                            .font(.caption.weight(.bold)).foregroundStyle(.black)
                            .padding(.horizontal, 10).frame(height: 26).background(Capsule().fill(accent))
                            .turned(cam.uiAngle)
                    }
                    .padding(.top, cam.mode == .video ? 52 : 12)
                }
            }
            // 줌 줄: 미리보기 아래 가운데. 누르면 그 렌즈, 좌우로 끌면 연속 줌 (엄지 하나로)
            .overlay(alignment: .bottom) {
                if cam.authorized == true { zoomBar.padding(.bottom, 12) }
            }
            .overlay(alignment: .topTrailing) {
                if cam.assist.histogram, !cam.histogram.isEmpty {
                    HistogramView(bins: cam.histogram).frame(width: 96, height: 44).padding(12).allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) {
                if cam.mode == .video, !cam.audioLevels.isEmpty {
                    VStack(spacing: 3) { ForEach(Array(cam.audioLevels.enumerated()), id: \.offset) { _, v in AudioBar(level: v) } }
                        .frame(width: 110).padding(8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.45)))
                        .padding(12).allowsHitTesting(false)
                        .accessibilityLabel("마이크 크기")
                }
            }
            .overlay(alignment: .top) {
                if cam.mode == .video {
                    Text(String(format: cam.isRecording ? "● %02d:%02d" : "%02d:%02d", cam.recordSeconds / 60, cam.recordSeconds % 60))
                        .font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(cam.isRecording ? .red : .white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.45)))
                        .turned(cam.uiAngle)
                        .padding(.top, abs(cam.uiAngle) == 90 ? 44 : 14)
                }
            }
        }
    }

    /// 지금 배율이 속한 렌즈 (그 칸에 실제 배율을 주황으로)
    private var activeLens: Int? {
        cam.lenses.lastIndex { $0.display <= cam.zoomDisplay + 0.05 } ?? (cam.lenses.isEmpty ? nil : 0)
    }

    private var zoomBar: some View {
        let lenses = cam.lenses.isEmpty ? [LensButton(display: 1, factor: 1)] : cam.lenses
        let active = activeLens ?? 0
        return HStack(spacing: 4) {
            ForEach(Array(lenses.enumerated()), id: \.offset) { i, b in
                let on = i == active
                Button { if !cam.lenses.isEmpty { cam.selectLens(b) } } label: {
                    Text(on ? Lenses.label((cam.zoomDisplay * 10).rounded() / 10) + "×" : Lenses.label(b.display))
                        .font(.system(size: on ? 13 : 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(on ? accent : Color.white)
                        .turned(cam.uiAngle)
                        .frame(width: on ? 44 : 34, height: on ? 44 : 34)
                        .background(Circle().fill(Color.black.opacity(on ? 0.6 : 0.4)))
                        .frame(width: 46, height: 46)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("\(Lenses.label(b.display))배 렌즈")
            }
        }
        .padding(.horizontal, 6)
        .background(Capsule().fill(Color.black.opacity(0.25)))
        .animation(.easeOut(duration: 0.15), value: active)
        .simultaneousGesture(DragGesture(minimumDistance: 6)
            .onChanged { g in
                // 오른쪽으로 160pt 끌면 약 2.7배 (지수라 어느 배율에서나 같은 느낌)
                cam.pinch(CGFloat(exp(Double(g.translation.width) / 160)), began: !zoomDragging)
                if !zoomDragging { zoomDragging = true; UISelectionFeedbackGenerator().selectionChanged() }
            }
            .onEnded { _ in zoomDragging = false })
        .onChange(of: active) { _ in if zoomDragging { UISelectionFeedbackGenerator().selectionChanged() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("줌")
        .accessibilityAdjustableAction { d in
            cam.pinch(1, began: true); cam.pinch(d == .increment ? 1.25 : 0.8, began: false)
        }
    }

    private func focus(_ p: CGPoint, in size: CGSize) {
        guard cam.authorized == true, cam.focus(viewPoint: p) else { return }
        focusPoint = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { if focusPoint == p { focusPoint = nil } }
    }

    // MARK: 서랍

    /// 닫혀 있으면 한 줄(프레임 · 손잡이 · 강도), 열면 필터 · 효과 · 보정.
    /// 편집 화면과 같은 값을 만지니 미리보기에 바로 보이고 그대로 찍힘
    private var drawer: some View {
        VStack(spacing: 0) {
            drawerBar
            if drawerOpen { drawerContent }
        }
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(white: 0.11)))
        .padding(.horizontal, 8).padding(.top, 8)
    }

    private func openDrawer(_ tab: DrawerTab) {
        if drawerOpen && drawerTab == tab { drawerOpen = false } else { drawerTab = tab; drawerOpen = true }
    }

    private var drawerBar: some View {
        HStack(spacing: 0) {
            Menu {
                ForEach(Frame.allCases, id: \.self) { f in
                    Button { app.settings.frame = f } label: {
                        if app.settings.frame == f { Label(f.label, systemImage: "checkmark") } else { Text(f.label) }
                    }
                }
                Divider()
                Button(app.settings.frameFlip ? "세로 프레임으로" : "가로 프레임으로") { app.settings.frameFlip.toggle() }
            } label: {
                Text(app.settings.frame.short).font(.system(size: 13, weight: .bold).monospacedDigit())
                    .padding(.horizontal, 6).frame(minWidth: 38, minHeight: 26)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white, lineWidth: 1.5))
                    .frame(width: 84, height: 56, alignment: .leading)
            }
            .accessibilityLabel("프레임 \(app.settings.frame.label)")
            Button { drawerOpen.toggle() } label: {
                Capsule().fill(Color.white.opacity(0.45)).frame(width: 44, height: 5)
                    .frame(maxWidth: .infinity).frame(height: 56).contentShape(Rectangle())
            }
            .simultaneousGesture(DragGesture(minimumDistance: 10).onEnded { g in
                if g.translation.height < -10 { drawerOpen = true } else if g.translation.height > 10 { drawerOpen = false }
            })
            .accessibilityLabel(drawerOpen ? "조절 닫기" : "조절 열기")
            Button { openDrawer(.filter) } label: {
                VStack(spacing: 1) {
                    Text("강도").foregroundStyle(.white.opacity(0.6))
                    Text(pct(app.settings.intensity)).monospacedDigit()
                }
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 84, height: 56, alignment: .trailing)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
    }

    private var drawerContent: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ForEach(DrawerTab.allCases, id: \.self) { t in Chip(title: t.rawValue, on: drawerTab == t) { drawerTab = t } }
                Spacer()
                if drawerTab == .adjust {
                    Button { app.settings.adjust = MakerParams() } label: {
                        Label("초기화", systemImage: "arrow.counterclockwise").font(.footnote)
                    }
                    .disabled(app.settings.adjust.isNeutral)
                } else {
                    Text("이름을 누르면 기본값").font(.caption).foregroundStyle(.gray)
                }
            }
            .padding(.horizontal, 14)
            Group {
                switch drawerTab {
                case .filter: filterTab
                case .effect: effectTab
                case .adjust: adjustTab
                }
            }
            .frame(height: 146)   // 보정 탭에서 넷째 줄이 반쯤 보여 더 있다는 걸 알 수 있게
        }
        .foregroundStyle(.white)
        .padding(.bottom, 12)
    }

    private var filterTab: some View {
        VStack(spacing: 12) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(app.recent.enumerated()), id: \.offset) { _, r in
                            Chip(title: "최근 · \(r.label)", on: false, tint: accent) { app.settings = r }
                        }
                        ForEach(app.entries) { e in
                            Chip(title: e.name, on: e.key == app.settings.lutKey, badge: !isPro && Pro.lockedLut(e.key)) { app.select(e) }.id(e.key)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                }
                .onAppear { if let k = app.settings.lutKey { proxy.scrollTo(k, anchor: .center) } }
            }
            // 원본(LUT 없음)에는 섞을 게 없어서 강도가 듣지 않음
            let noLut = app.entry(app.settings.lutKey)?.lut == nil
            SliderRow(title: "강도", value: $app.settings.intensity, range: 0...1, def: 1, format: pct)
                .disabled(noLut).opacity(noLut ? 0.4 : 1)
                .padding(.horizontal, 14)
        }
    }

    private var effectTab: some View {
        VStack(spacing: 18) {
            SliderRow(title: "그레인", value: $app.settings.grain, range: 0...1, def: 0, format: pct)
            SliderRow(title: "비네팅", value: $app.settings.vignette, range: 0...1, def: 0, format: pct)
            SliderRow(title: isPro ? "할레이션" : "할레이션 PRO", value: $app.settings.halation, range: 0...1, def: 0, format: pct)
            Toggle(isPro ? "날짜 스탬프" : "날짜 스탬프 PRO", isOn: $app.settings.dateStamp).tint(accent).font(.subheadline)
        }
        .padding(.horizontal, 14)
    }

    private var adjustTab: some View {
        ScrollView {
            VStack(spacing: 12) {
                SliderRow(title: "노출", value: $app.settings.adjust.exposure, range: -2...2, def: 0) { String(format: "%+.1f", $0) }
                SliderRow(title: "대비", value: $app.settings.adjust.contrast, range: -1...1, def: 0, format: signedPct)
                SliderRow(title: "하이라이트", value: $app.settings.adjust.highlights, range: -1...1, def: 0, format: signedPct)
                SliderRow(title: "그림자", value: $app.settings.adjust.shadows, range: -1...1, def: 0, format: signedPct)
                SliderRow(title: "채도", value: $app.settings.adjust.saturation, range: -1...1, def: 0, format: signedPct)
                SliderRow(title: "색온도", value: $app.settings.adjust.temperature, range: -1...1, def: 0, format: signedPct)
                SliderRow(title: "틴트", value: $app.settings.adjust.tint, range: -1...1, def: 0, format: signedPct)
                SliderRow(title: "페이드", value: $app.settings.adjust.fade, range: 0...1, def: 0, format: pct)
            }
            .padding(.horizontal, 14).padding(.bottom, 8)
        }
    }

    // MARK: 수동 줄

    /// 셔터 · ISO · 화이트밸런스. 누르면 아래 눈금자가 그 값이 되고, 눈금자를 끌면 수동(주황)
    private var manualRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                manualChip(.shutter, "S", Manual.shutterLabel(cam.shutter), set: cam.manualExposure)
                manualChip(.iso, "ISO", "\(Int(cam.iso.rounded()))", set: cam.manualExposure)
                manualChip(.wb, "WB", "\(Int(cam.kelvin))K", set: cam.manualWB)
                manualChip(.tint, "TINT", String(format: "%+.0f", cam.wbTint), set: cam.manualWB)
                manualChip(.focus, "FOCUS", String(format: "%.2f", cam.lensPosition), set: cam.manualFocus)
                Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1, height: 18).padding(.horizontal, 2)
                assistChip("PEAK", cam.assist.peaking, "초점 피킹") { if cam.assist.peaking || store.require("초점 피킹 · 제브라 · 히스토그램") { cam.assist.peaking.toggle() } }
                assistChip("ZEBRA", cam.assist.zebra, "제브라") { if cam.assist.zebra || store.require("초점 피킹 · 제브라 · 히스토그램") { cam.assist.zebra.toggle() } }
                assistChip("HIST", cam.assist.histogram, "히스토그램") { if cam.assist.histogram || store.require("초점 피킹 · 제브라 · 히스토그램") { cam.assist.histogram.toggle() } }
            }
            .padding(.horizontal, 14)
        }
        .padding(.top, 8)
    }

    private func assistChip(_ name: String, _ on: Bool, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? Color.black : Color.white)
                .padding(.horizontal, 11).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(on ? accent : Color.white.opacity(0.08)))
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func manualChip(_ p: ManualParam, _ name: String, _ value: String, set: Bool) -> some View {
        Button { manual = manual == p ? nil : p } label: {
            HStack(spacing: 5) {
                Text(name).foregroundStyle(Color.white.opacity(0.55))
                Text(value).monospacedDigit().foregroundStyle(set ? accent : Color.white)
                if !set { Text("A").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.white.opacity(0.45)) }
            }
            .font(.system(size: 13, weight: .semibold))
            .padding(.horizontal, 11).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(manual == p ? 0.22 : 0.08)))
        }
        .accessibilityLabel(["S": "셔터", "WB": "화이트밸런스", "TINT": "틴트", "FOCUS": "초점"][name] ?? name)
        .accessibilityValue(set ? value : "자동 \(value)")
    }

    /// 왼쪽: 지금 값 (누르면 자동으로) · 가운데: 눈금자
    @ViewBuilder private func manualControl(_ p: ManualParam) -> some View {
        let set: Bool = { switch p { case .wb, .tint: return cam.manualWB; case .focus: return cam.manualFocus; default: return cam.manualExposure } }()
        Button {
            switch p { case .wb, .tint: cam.autoWB(); case .focus: cam.autoFocus(); default: cam.autoExposure() }
        } label: {
            VStack(spacing: 1) {
                Text(set ? "AUTO" : "자동").monospacedDigit()
                Text({ switch p { case .shutter: return "셔터"; case .iso: return "ISO"; case .wb: return "WB"; case .tint: return "틴트"; case .focus: return "초점" } }())
            }
            .foregroundStyle(set ? accent : Color.white.opacity(0.5))
            .turned(cam.uiAngle)
            .frame(width: 84, height: 56)
        }
        .disabled(!set)
        .accessibilityLabel("자동으로")
        switch p {
        case .shutter:
            StepRuler(index: Binding(get: { Manual.nearest(cam.shutterSteps, cam.shutter) }, set: { cam.setShutter(cam.shutterSteps[$0]) }),
                      count: cam.shutterSteps.count).frame(height: 40).padding(.horizontal, 26)
        case .iso:
            StepRuler(index: Binding(get: { Manual.nearest(cam.isoSteps, cam.iso) }, set: { cam.setISO(cam.isoSteps[$0]) }),
                      count: cam.isoSteps.count).frame(height: 40).padding(.horizontal, 26)
        case .wb:
            StepRuler(index: Binding(get: { Manual.nearest(Manual.kelvins, cam.kelvin) }, set: { cam.setKelvin(Manual.kelvins[$0]) }),
                      count: Manual.kelvins.count, major: 5).frame(height: 40).padding(.horizontal, 26)
        case .tint:
            // −150...150 을 10 단위로
            StepRuler(index: Binding(get: { Int((cam.wbTint / 10).rounded()) + 15 }, set: { cam.setTint(Float($0 - 15) * 10) }),
                      count: 31, major: 5).frame(height: 40).padding(.horizontal, 26)
        case .focus:
            StepRuler(index: Binding(get: { Int((cam.lensPosition * 50).rounded()) }, set: { cam.setFocus(Float($0) / 50) }),
                      count: 51, major: 5).frame(height: 40).padding(.horizontal, 26)
        }
    }

    // MARK: 노출 줄

    /// 왼쪽 노출 값(누르면 0) · 가운데 눈금자 · 오른쪽 지금 LUT (누르면 서랍의 필터)
    private var exposureRow: some View {
        HStack(spacing: 0) {
            if let p = manual {
                manualControl(p)
            } else if cam.matchActive {
                // 색 맞추기 중에는 눈금자가 색온도
                Button { app.settings.adjust.temperature = 0 } label: {
                    VStack(spacing: 1) {
                        Text(String(format: "%+.1f", app.settings.adjust.temperature)).monospacedDigit()
                        Text("색온도")
                    }
                    .foregroundStyle(cam.colorMatched ? accent : Color.white)
                    .turned(cam.uiAngle)
                    .frame(width: 84, height: 56)
                }
                .accessibilityLabel("색온도 0 으로")
                ExposureRuler(value: $app.settings.adjust.temperature, range: -1...1, numbers: false)
                    .frame(height: 40).padding(.horizontal, 26)
            } else {
            Button { cam.setExposureBias(0) } label: {
                VStack(spacing: 1) {
                    Text(String(format: "%+.1f", cam.exposureBias)).monospacedDigit()
                    Text("EV")
                }
                .foregroundStyle(cam.exposureBias == 0 ? Color.white : accent)
                .turned(cam.uiAngle)
                .frame(width: 84, height: 56)
            }
            .accessibilityLabel("노출 보정 0 으로")
            // 기기가 되는 범위 안에서 ±2
            ExposureRuler(value: Binding(get: { cam.exposureBias }, set: { cam.setExposureBias($0) }),
                          range: max(-2, cam.exposureRange.lowerBound)...min(2, cam.exposureRange.upperBound))
                .frame(height: 40).padding(.horizontal, 26)
            }
            Button { openDrawer(.filter) } label: {
                // 가로로 돌리면 칸 높이(56) 안에 들어가게 좁혀서
                Text(app.settings.lutName).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.6)
                    .frame(width: abs(cam.uiAngle) == 90 ? 54 : 84)
                    .turned(cam.uiAngle)
                    .frame(width: 84, height: 56)
            }
        }
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 6).padding(.top, 6)
    }

    // MARK: 아래

    private var bottomBar: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                thumbButton
                lensButton.frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
            ShutterButton(video: cam.mode == .video, recording: cam.isRecording) {
                if cam.mode == .video { cam.toggleRecording() } else { cam.capturePhoto() }
            }
            .disabled(cam.authorized != true)
            actionPill.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
    }

    /// 방금 찍은 사진. 누르면 그 원본을 편집 화면에서
    private var thumbButton: some View {
        Button {
            // 잠금화면에선 앱을 열어서 (잠금 해제 후) 편집
            if let lock { lock.openApp(); return }
            if let img = cam.lastOriginal { cam.pause(); editor = EditorItem(source: .photo(img)) }
            else { cam.message = "먼저 찍거나 오른쪽 아래 앨범 버튼으로 사진·영상을 고르세요" }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.1))
                if let t = cam.lastThumb { Image(uiImage: t).resizable().scaledToFill() }
                else { Image(systemName: "slider.horizontal.3").foregroundStyle(.white.opacity(0.5)) }
                if cam.processing > 0 { ProgressView().tint(.white) }
            }
            .frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 14))
            .turned(cam.uiAngle)
        }
        .accessibilityLabel("방금 찍은 사진 편집")
    }

    /// 지금 배율과 렌즈 점 (폰에 있는 렌즈만큼). 누르면 다음 렌즈로, 마지막이면 처음으로
    private var lensButton: some View {
        let current = cam.lenses.firstIndex { abs($0.display - cam.zoomDisplay) < 0.05 }
        return Button {
            if let next = cam.lenses.first(where: { $0.display > cam.zoomDisplay + 0.05 }) ?? cam.lenses.first { cam.selectLens(next) }
        } label: {
            HStack(spacing: 8) {
                VStack(spacing: 0) {
                    Text(Lenses.label((cam.zoomDisplay * 10).rounded() / 10) + "×")
                        .font(.system(size: 20, weight: .semibold).monospacedDigit())
                    Text("렌즈").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                }
                if cam.lenses.count > 1 {
                    VStack(spacing: 4) {
                        ForEach(Array(cam.lenses.indices), id: \.self) { i in
                            Circle().fill(i == current ? accent : Color.white.opacity(0.35))
                                .frame(width: i == current ? 7 : 4, height: i == current ? 7 : 4)
                        }
                    }
                    .frame(width: 8)
                }
            }
            .foregroundStyle(.white)
            .turned(cam.uiAngle)
            .frame(height: 58)
        }
        .disabled(cam.lenses.isEmpty)
        .accessibilityLabel("렌즈 바꾸기")
    }

    /// 앨범에서 열기 · 전면/후면 전환
    private var actionPill: some View {
        HStack(spacing: 0) {
            if let lock {
                Button { lock.openApp() } label: { Image(systemName: "arrow.up.forward.app").turned(cam.uiAngle).frame(width: 54, height: 56) }
                    .accessibilityLabel("앱 열기")
            } else {
                // photoLibrary 를 주면 원본 사진 ID 가 같이 와서 '원본에 덮어쓰기' 가 됨
                PhotosPicker(selection: $pick, matching: .any(of: [.images, .videos]), photoLibrary: .shared()) {
                    Group {
                        if loadingPick { ProgressView().tint(.white) } else { Image(systemName: "photo.on.rectangle") }
                    }
                    .turned(cam.uiAngle)
                    .frame(width: 54, height: 56)
                }
                .accessibilityLabel("앨범에서 열기")
            }
            Button { cam.switchCamera() } label: {
                Image(systemName: "arrow.triangle.2.circlepath").turned(cam.uiAngle).frame(width: 54, height: 56)
            }
            .disabled(cam.isRecording)
            .accessibilityLabel("전면 · 후면 전환")
        }
        .font(.system(size: 20, weight: .medium))
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color(white: 0.09)))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.14), lineWidth: 1))
    }
}

private extension View {
    /// 폰을 가로로 들면 아이콘 · 글자만 그 방향으로 돌림 (자리는 그대로)
    func turned(_ degrees: Double) -> some View {
        rotationEffect(.degrees(degrees)).animation(.easeInOut(duration: 0.25), value: degrees)
    }
}

private extension Frame {
    /// 서랍의 네모 안에 들어갈 짧은 이름
    var short: String { self == .scope ? "2.39" : label }
}

// MARK: - 작은 부품들

struct Chip: View {
    let title: String
    let on: Bool
    var tint: Color = .white
    var badge = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                if badge { ProBadge() }
            }
            .font(.footnote.weight(on ? .bold : .regular)).lineLimit(1)
                .foregroundStyle(on ? Color.black : tint)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(on ? accent : Color.white.opacity(0.12)))
        }
    }
}

/// 작은 「PRO」 표시
struct ProBadge: View {
    var body: some View {
        Text("PRO").font(.system(size: 8, weight: .heavy)).foregroundStyle(.black)
            .padding(.horizontal, 3).padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 3).fill(accent))
    }
}

struct ShutterButton: View {
    let video: Bool
    let recording: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if video {
                    Circle().stroke(Color.white, lineWidth: 4).frame(width: 70, height: 70)
                    RoundedRectangle(cornerRadius: recording ? 6 : 29).fill(Color.red)
                        .frame(width: recording ? 28 : 58, height: recording ? 28 : 58)
                } else {
                    Circle().fill(Color.white).frame(width: 72, height: 72)
                }
            }
            .frame(width: 74, height: 74)
            .animation(.easeInOut(duration: 0.15), value: recording)
        }
    }
}

/// 노출 보정 눈금자 (⅓ 눈금). 좌우로 끌어서 맞추고 두 번 누르면 0
struct ExposureRuler: View {
    @Binding var value: Float
    let range: ClosedRange<Float>
    /// 눈금 위 숫자 (색온도처럼 ±1 범위에서는 끔)
    var numbers = true
    @State private var start: Float?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let span = max(range.upperBound - range.lowerBound, 0.01)
            let x = { (v: Float) -> CGFloat in CGFloat((min(max(v, range.lowerBound), range.upperBound) - range.lowerBound) / span) * w }
            ZStack {
                ForEach(0...12, id: \.self) { i in
                    let v = range.lowerBound + span * Float(i) / 12
                    let major = i % 3 == 0
                    Rectangle().fill(Color.white.opacity(major ? 0.75 : 0.3))
                        .frame(width: 1, height: major ? 13 : 9)
                        .position(x: x(v), y: h - 9)
                    if major && numbers {
                        Text(abs(v) < 0.05 ? "0" : String(format: "%+.0f", v))
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(abs(v - value) < 0.5 ? 1 : 0.4))
                            .position(x: x(v), y: 7)
                    }
                }
                Rectangle().fill(accent).frame(width: 3, height: 18).position(x: x(value), y: h - 9)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { g in
                    if start == nil { start = value }
                    let v = min(max((start ?? 0) + Float(g.translation.width / max(w, 1)) * span, range.lowerBound), range.upperBound)
                    let r = (v * 10).rounded() / 10
                    value = r == 0 ? 0 : r   // -0.0 이 "-0.0" 으로 보이지 않게
                }
                .onEnded { _ in start = nil })
            .onTapGesture(count: 2) { value = 0 }
        }
        .accessibilityLabel("노출 보정")
        .accessibilityValue(String(format: "%+.1f", value))
    }
}

/// 정해진 눈금(셔터 · ISO · 색온도) 사이를 끌어서 고르는 눈금자
struct StepRuler: View {
    @Binding var index: Int
    let count: Int
    var major = 3
    @State private var start: Int?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let n = max(count - 1, 1)
            let x = { (i: Int) -> CGFloat in CGFloat(min(max(i, 0), n)) / CGFloat(n) * w }
            ZStack {
                ForEach(0..<max(count, 1), id: \.self) { i in
                    Rectangle().fill(Color.white.opacity(i % major == 0 ? 0.75 : 0.3))
                        .frame(width: 1, height: i % major == 0 ? 13 : 9)
                        .position(x: x(i), y: h - 9)
                }
                Rectangle().fill(accent).frame(width: 3, height: 18).position(x: x(index), y: h - 9)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 4)
                .onChanged { g in
                    if start == nil { start = index }
                    let i = min(max((start ?? 0) + Int((g.translation.width / max(w, 1) * CGFloat(n)).rounded()), 0), n)
                    if i != index { index = i }
                }
                .onEnded { _ in start = nil })
        }
        .accessibilityLabel("수동 값")
    }
}

/// 밝기 분포 (왼쪽 어두움 → 오른쪽 밝음)
struct HistogramView: View {
    let bins: [Float]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width / CGFloat(max(bins.count, 1)), h = geo.size.height
            Path { p in
                for (i, v) in bins.enumerated() {
                    let bh = CGFloat(min(max(v, 0), 1)) * h
                    p.addRect(CGRect(x: CGFloat(i) * w, y: h - bh, width: w, height: bh))
                }
            }
            .fill(Color.white.opacity(0.85))
        }
        .background(Color.black.opacity(0.45))
        .overlay(Rectangle().stroke(Color.white.opacity(0.3), lineWidth: 1))
        .accessibilityLabel("히스토그램")
    }
}

/// 마이크 크기 막대 (−60 dB...0 dB). −12 dB 위는 노랑, −3 dB 위는 빨강
struct AudioBar: View {
    let level: Float

    var body: some View {
        GeometryReader { geo in
            let v = CGFloat(min(max(level, 0), 1))
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.18))
                Rectangle().fill(v > 0.95 ? Color.red : (v > 0.8 ? Color.yellow : Color.green)).frame(width: geo.size.width * v)
            }
        }
        .frame(height: 5)
    }
}

struct Toast: View {
    @Binding var message: String?

    var body: some View {
        if let m = message {
            Text(m).font(.footnote).foregroundStyle(.white).multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Capsule().fill(Color.black.opacity(0.75)))
                .onAppear {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { if message == m { message = nil } }
                }
                .id(m)
        }
    }
}
