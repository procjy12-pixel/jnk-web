import Foundation
import StoreKit

/// 시네모리 PRO 구독 (StoreKit 2). 연간 · 월간, 같은 구독 그룹.
@MainActor
final class Store: ObservableObject {
    static let shared = Store()
    static let yearly = "com.youngfof.filter.pro.yearly"
    static let monthly = "com.youngfof.filter.pro.monthly"
    static let ids = [yearly, monthly]
    private static let cacheKey = "pro.active"
    /// 대표님 시험 기간: 전부 무료로 열어 둠 (출시 전에 false 로)
    static let everythingFree = false
    /// 구독 없이 PRO 기능으로 찍을 수 있는 장수
    static let freeShots = 5
    private static let usedKey = "pro.freeShotsUsed"

    @Published private(set) var products: [Product] = []
    @Published private(set) var isPro: Bool
    /// 무료 체험을 받을 수 있나 (연간)
    @Published private(set) var trialEligible = false
    /// nil 이 아니면 결제 화면을 띄움 (빈 문자열 = 그냥 열기)
    @Published var paywallReason: String?
    @Published private(set) var busy = false
    @Published var message: String?
    /// 남은 무료 PRO 촬영 장수
    @Published private(set) var freeLeft = 0

    private var listener: Task<Void, Never>?

    init() {
        isPro = UserDefaults.standard.bool(forKey: Self.cacheKey) || Self.everythingFree
        freeLeft = max(0, Self.freeShots - UserDefaults.standard.integer(forKey: Self.usedKey))
        #if targetEnvironment(simulator)
        if let v = ProcessInfo.processInfo.environment["SHOT_PRO"] { isPro = v == "1" }
        #endif
    }

    func start() {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            for await r in Transaction.updates {
                if case .verified(let t) = r { await t.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh(); await loadProducts() }
    }

    func loadProducts() async {
        guard let ps = try? await Product.products(for: Self.ids), !ps.isEmpty else { return }
        products = ps.sorted { a, _ in a.id == Self.yearly }
        if let y = ps.first(where: { $0.id == Self.yearly }), let sub = y.subscription {
            let eligible = await sub.isEligibleForIntroOffer
            trialEligible = sub.introductoryOffer != nil && eligible
        }
    }

    func refresh() async {
        var on = false
        for await r in Transaction.currentEntitlements {
            if case .verified(let t) = r, Self.ids.contains(t.productID), t.revocationDate == nil { on = true }
        }
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["SHOT_PRO"] != nil { return }
        #endif
        set(on)
    }

    private func set(_ on: Bool) {
        isPro = on || Self.everythingFree
        UserDefaults.standard.set(on, forKey: Self.cacheKey)
        if on { paywallReason = nil }
    }

    func buy(_ p: Product) async {
        busy = true; defer { busy = false }
        do {
            switch try await p.purchase() {
            case .success(let v):
                if case .verified(let t) = v { await t.finish(); await refresh() }
                if isPro { message = "PRO 가 열렸어요" }
            case .pending: message = "결제 승인을 기다리고 있어요"
            default: break
            }
        } catch { message = error.localizedDescription }
    }

    func restore() async {
        busy = true; defer { busy = false }
        try? await AppStore.sync()
        await refresh()
        message = isPro ? "구독을 복원했어요" : "복원할 구독이 없어요"
    }

    /// PRO 기능을 안 쓰거나 PRO 면 true. 아니면 결제 화면을 띄우고 false
    /// 구독이 없어도 처음 5장(영상은 한 번에 1장으로 셈)은 PRO 기능 그대로 찍힘
    func allow(_ reasons: [String]) -> Bool {
        if reasons.isEmpty || isPro { return true }
        if freeLeft > 0 {
            freeLeft -= 1
            UserDefaults.standard.set(Self.freeShots - freeLeft, forKey: Self.usedKey)
            message = freeLeft > 0 ? "PRO 무료 촬영 \(freeLeft)장 남았어요" : "PRO 무료 촬영을 다 썼어요"
            return true
        }
        return require(reasons.joined(separator: " · "))
    }

    /// PRO 면 true. 아니면 결제 화면을 띄우고 false
    @discardableResult
    func require(_ reason: String) -> Bool {
        if isPro { return true }
        paywallReason = reason
        return false
    }
}
