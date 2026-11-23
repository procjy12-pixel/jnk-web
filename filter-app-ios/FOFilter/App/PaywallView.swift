import StoreKit
import SwiftUI

/// 시네모리 PRO 결제 화면. 경쟁 앱 리뷰의 불만(해지 버튼 없음 · 「평생 무료」 같은 오해 문구)을 피해
/// 가격 · 갱신 · 해지 방법을 한 화면에 그대로 보여 줍니다.
struct PaywallView: View {
    @ObservedObject var store = Store.shared
    let reason: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var pick = Store.yearly
    @State private var manage = false

    /// 화면에 그릴 요금제 한 줄
    struct Plan { let id: String; let price: Decimal; let displayPrice: String; let trial: String?; let product: Product? }

    private var plansList: [Plan] {
        #if targetEnvironment(simulator)
        if store.products.isEmpty, ProcessInfo.processInfo.environment["SHOT_PAYWALL"] != nil {
            return [Plan(id: Store.yearly, price: 29800, displayPrice: "₩29,800", trial: "7일 무료 체험", product: nil),
                    Plan(id: Store.monthly, price: 6500, displayPrice: "₩6,500", trial: nil, product: nil)]
        }
        #endif
        return store.products.map { p in
            Plan(id: p.id, price: p.price, displayPrice: p.displayPrice,
                 trial: p.id == Store.yearly && store.trialEligible ? trialText(p) : nil, product: p)
        }
    }
    private var yearly: Plan? { plansList.first { $0.id == Store.yearly } }
    private var monthly: Plan? { plansList.first { $0.id == Store.monthly } }
    private var selected: Product? { plansList.first { $0.id == pick }?.product }
    private var trialOn: Bool { yearly?.trial != nil }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if !reason.isEmpty {
                        Label("지금 쓰신 기능: \(reason)", systemImage: "lock.open")
                            .font(.footnote.weight(.semibold)).foregroundStyle(accent)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(accent.opacity(0.12)))
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Pro.benefits, id: \.title) { b in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: b.icon).font(.system(size: 17, weight: .medium)).foregroundStyle(accent)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(b.title).font(.system(size: 15, weight: .semibold))
                                    Text(b.detail).font(.footnote).foregroundStyle(.white.opacity(0.6))
                                }
                            }
                        }
                    }
                    plans
                    buyButton
                    footer
                }
                .padding(.horizontal, 22).padding(.top, 56).padding(.bottom, 30)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                    .frame(width: 40, height: 40).background(Circle().fill(Color.white.opacity(0.1)))
            }
            .padding(14)
            .accessibilityLabel("닫기")
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .bottom) { Toast(message: $store.message).padding(.bottom, 30) }
        .task { if store.products.isEmpty { await store.loadProducts() } }
        .onChange(of: store.isPro) { on in if on { dismiss() } }
        .manageSubscriptionsSheet(isPresented: $manage)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Cinemory").font(Font(WatermarkRenderer.font(.scriptEn, size: 44))).foregroundColor(.white)
                + Text("  PRO").font(.system(size: 20, weight: .heavy)).foregroundColor(accent)
            Text("필름 카메라 감성과 시네마 카메라 조작을\n한 앱에서 전부").font(.system(size: 20, weight: .bold)).lineSpacing(3)
        }
    }

    private var plans: some View {
        VStack(spacing: 10) {
            if let y = yearly {
                planRow(y, title: "연간", badge: saving.map { "\($0)% 절약" },
                        detail: "월 \(won(y.price / 12)) 꼴", trial: y.trial)
            }
            if let m = monthly {
                planRow(m, title: "월간", badge: nil, detail: "언제든 해지", trial: nil)
            }
            if plansList.isEmpty {
                ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: 120)
            }
        }
    }

    private func planRow(_ p: Plan, title: String, badge: String?, detail: String, trial: String?) -> some View {
        let on = pick == p.id
        return Button { pick = p.id } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 22))
                    .foregroundStyle(on ? accent : .white.opacity(0.35))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 16, weight: .bold))
                        if let badge {
                            Text(badge).font(.system(size: 11, weight: .heavy)).foregroundStyle(.black)
                                .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().fill(accent))
                        }
                    }
                    Text(trial ?? detail).font(.footnote).foregroundStyle(trial != nil ? accent : .white.opacity(0.6))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(p.displayPrice).font(.system(size: 17, weight: .bold)).monospacedDigit()
                    Text(p.id == Store.yearly ? "/ 년" : "/ 월").font(.caption).foregroundStyle(.white.opacity(0.5))
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(on ? 0.1 : 0.04)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(on ? accent : Color.white.opacity(0.15), lineWidth: on ? 2 : 1))
        }
        .buttonStyle(.plain)
    }

    private var buyButton: some View {
        Button {
            guard let p = selected else { return }
            Task { await store.buy(p) }
        } label: {
            ZStack {
                if store.busy { ProgressView().tint(.black) } else {
                    Text(pick == Store.yearly && trialOn ? "7일 무료로 시작하기".replacingOccurrences(of: "7일", with: (yearly?.trial ?? "").components(separatedBy: " ").first ?? "") : "PRO 시작하기")
                        .font(.system(size: 17, weight: .bold))
                }
            }
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(RoundedRectangle(cornerRadius: 14).fill(accent))
        }
        .disabled(selected == nil || store.busy)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(renewText).font(.caption).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Button("구매 복원") { Task { await store.restore() } }
                Button("구독 관리 · 해지") { manage = true }
            }
            .font(.footnote.weight(.semibold))
            HStack(spacing: 16) {
                Button("이용약관") { openURL(URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!) }
                Button("개인정보 처리방침") { openURL(URL(string: "https://cinemory.pages.dev/#privacy")!) }
            }
            .font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .tint(.white)
    }

    private var renewText: String {
        var t = "구독은 기간이 끝나기 24시간 전까지 해지하지 않으면 같은 가격으로 자동 갱신되고, Apple ID 로 결제돼요. "
        if let tt = yearly?.trial {
            t += "\(tt)이 끝나면 연간 요금이 결제되며, 체험 중에 해지하면 결제되지 않아요. "
        }
        t += "해지는 이 화면의 「구독 관리 · 해지」나 설정 > Apple ID > 구독에서 언제든 할 수 있어요."
        return t
    }

    private func trialText(_ p: Product) -> String? {
        guard let o = p.subscription?.introductoryOffer, o.paymentMode == .freeTrial else { return nil }
        let n = o.period.value
        switch o.period.unit {
        case .day: return "\(n)일 무료 체험"
        case .week: return "\(n * 7)일 무료 체험"
        case .month: return "\(n)개월 무료 체험"
        default: return "무료 체험"
        }
    }

    /// 원 단위를 100원 단위로 반올림해 「₩2,500」 처럼
    private func won(_ v: Decimal) -> String {
        let n = ((v as NSDecimalNumber).doubleValue / 100).rounded() * 100
        let f = NumberFormatter(); f.numberStyle = .decimal
        return "₩" + (f.string(from: NSNumber(value: n)) ?? "\(Int(n))")
    }

    private var saving: Int? {
        guard let y = yearly, let m = monthly, m.price > 0 else { return nil }
        _ = y
        let full = (m.price * 12) as NSDecimalNumber, yp = y.price as NSDecimalNumber
        let pct = Int(((1 - yp.doubleValue / full.doubleValue) * 100).rounded())
        return pct > 0 ? pct : nil
    }
}
