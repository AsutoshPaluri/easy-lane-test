import Foundation

public struct BudgetLimits: Equatable {
    public var monthly: [BillingSKU: Int]
    public var daily: [BillingSKU: Int]

    public init(monthly: [BillingSKU: Int], daily: [BillingSKU: Int]) {
        self.monthly = monthly
        self.daily = daily
    }

    /// Asutosh's caps: 4,000 Pro and 800 Enterprise a month (about 130 and 26 a day),
    /// a 20% buffer under Google's free caps.
    public static let asutosh = BudgetLimits(
        monthly: [.essentials: 8000, .pro: 4000, .enterprise: 800],
        daily: [.essentials: 260, .pro: 130, .enterprise: 26]
    )
}

public struct BudgetState: Codable, Equatable {
    public var monthKey: String?
    public var monthCounts: [String: Int] = [:]
    public var dayKey: String?
    public var dayCounts: [String: Int] = [:]

    public init() {}
}

public protocol BudgetStore: AnyObject {
    func load() -> BudgetState
    func save(_ state: BudgetState)
}

public final class InMemoryBudgetStore: BudgetStore {
    private var state: BudgetState
    public init(_ state: BudgetState = BudgetState()) { self.state = state }
    public func load() -> BudgetState { state }
    public func save(_ state: BudgetState) { self.state = state }
}

public final class UserDefaultsBudgetStore: BudgetStore {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "callBudget.v1") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> BudgetState {
        guard let data = defaults.data(forKey: key),
              let state = try? JSONDecoder().decode(BudgetState.self, from: data) else {
            return BudgetState()
        }
        return state
    }

    public func save(_ state: BudgetState) {
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: key)
        }
    }
}

/// Counts calls per SKU per UTC day and month (Google bills by month) and refuses
/// calls past the caps. This is a client-side guard; the Cloud Console quota is the
/// hard backstop.
public final class CallBudget {
    public let limits: BudgetLimits
    private let store: BudgetStore
    private var state: BudgetState

    public init(limits: BudgetLimits = .asutosh, store: BudgetStore = InMemoryBudgetStore()) {
        self.limits = limits
        self.store = store
        self.state = store.load()
    }

    private static let utcCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    static func keys(for date: Date) -> (month: String, day: String) {
        let parts = utcCalendar.dateComponents([.year, .month, .day], from: date)
        let y = parts.year ?? 0, m = parts.month ?? 0, d = parts.day ?? 0
        return (String(format: "%04ld-%02ld", y, m), String(format: "%04ld-%02ld-%02ld", y, m, d))
    }

    public func used(_ sku: BillingSKU, at now: Date) -> (month: Int, day: Int) {
        let k = Self.keys(for: now)
        let month = state.monthKey == k.month ? (state.monthCounts[sku.rawValue] ?? 0) : 0
        let day = state.dayKey == k.day ? (state.dayCounts[sku.rawValue] ?? 0) : 0
        return (month, day)
    }

    public func canSpend(_ sku: BillingSKU, at now: Date, count: Int = 1) -> Bool {
        let u = used(sku, at: now)
        return u.month + count <= (limits.monthly[sku] ?? 0) && u.day + count <= (limits.daily[sku] ?? 0)
    }

    public func record(_ sku: BillingSKU, at now: Date, count: Int = 1) {
        let k = Self.keys(for: now)
        if state.monthKey != k.month {
            state.monthKey = k.month
            state.monthCounts = [:]
        }
        if state.dayKey != k.day {
            state.dayKey = k.day
            state.dayCounts = [:]
        }
        state.monthCounts[sku.rawValue, default: 0] += count
        state.dayCounts[sku.rawValue, default: 0] += count
        store.save(state)
    }
}
