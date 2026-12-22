import Combine
import Foundation

struct UsageSnapshot: Equatable, Sendable {
    let todayRequests: Int
    let monthRequests: Int
    let monthEstimatedTokens: Int
    let monthEstimatedCostEUR: Double
    let monthlyBudgetEUR: Double

    var budgetProgress: Double {
        guard monthlyBudgetEUR > 0 else { return 0 }
        return min(1.0, max(0.0, monthEstimatedCostEUR / monthlyBudgetEUR))
    }

    var formattedCostSummary: String {
        String(format: "%.2f € / %.2f €", monthEstimatedCostEUR, monthlyBudgetEUR)
    }
}

/// Thread-safe local tracker for Vertex AI request counts and estimated Google Cloud credit usage.
final class UsageTracker: ObservableObject, @unchecked Sendable {
    static let shared = UsageTracker()
    static let defaultMonthlyBudgetEUR: Double = 9.11 // 10 $/month Google AI Pro credit

    private enum Keys {
        static let dayKey = "maya.usage.dayKey"
        static let monthKey = "maya.usage.monthKey"
        static let todayRequests = "maya.usage.todayRequests"
        static let monthRequests = "maya.usage.monthRequests"
        static let monthTokens = "maya.usage.monthTokens"
        static let monthCostEUR = "maya.usage.monthCostEUR"
    }

    private let lock = NSLock()
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func recordRequest(
        model: String,
        inputChars: Int,
        outputChars: Int,
        hadImage: Bool = false,
        now: Date = Date()
    ) {
        lock.lock()
        rolloverIfNeededLocked(now: now)

        let estInTokens = max(60, inputChars / 4) + (hadImage ? 260 : 0)
        let estOutTokens = max(20, outputChars / 4)
        let totalTokens = estInTokens + estOutTokens

        // Conservative blended Vertex AI Flash / Flash-Lite pricing in EUR per 1M tokens
        let lowerModel = model.lowercased()
        let inPricePerM: Double
        let outPricePerM: Double
        if lowerModel.contains("lite") {
            inPricePerM = 0.09
            outPricePerM = 0.36
        } else {
            inPricePerM = 0.28
            outPricePerM = 2.25
        }
        let cost = (Double(estInTokens) / 1_000_000.0) * inPricePerM
            + (Double(estOutTokens) / 1_000_000.0) * outPricePerM

        defaults.set(defaults.integer(forKey: Keys.todayRequests) + 1, forKey: Keys.todayRequests)
        defaults.set(defaults.integer(forKey: Keys.monthRequests) + 1, forKey: Keys.monthRequests)
        defaults.set(defaults.integer(forKey: Keys.monthTokens) + totalTokens, forKey: Keys.monthTokens)
        defaults.set(defaults.double(forKey: Keys.monthCostEUR) + cost, forKey: Keys.monthCostEUR)
        lock.unlock()

        Task { @MainActor [weak self] in
            self?.objectWillChange.send()
        }
    }

    func snapshot(now: Date = Date()) -> UsageSnapshot {
        lock.lock()
        rolloverIfNeededLocked(now: now)
        let snap = UsageSnapshot(
            todayRequests: defaults.integer(forKey: Keys.todayRequests),
            monthRequests: defaults.integer(forKey: Keys.monthRequests),
            monthEstimatedTokens: defaults.integer(forKey: Keys.monthTokens),
            monthEstimatedCostEUR: defaults.double(forKey: Keys.monthCostEUR),
            monthlyBudgetEUR: Self.defaultMonthlyBudgetEUR
        )
        lock.unlock()
        return snap
    }

    func reset() {
        lock.lock()
        defaults.set(0, forKey: Keys.todayRequests)
        defaults.set(0, forKey: Keys.monthRequests)
        defaults.set(0, forKey: Keys.monthTokens)
        defaults.set(0.0, forKey: Keys.monthCostEUR)
        lock.unlock()

        Task { @MainActor [weak self] in
            self?.objectWillChange.send()
        }
    }

    private func rolloverIfNeededLocked(now: Date) {
        let currentDay = Self.dayIdentifier(for: now)
        let currentMonth = Self.monthIdentifier(for: now)

        if defaults.string(forKey: Keys.dayKey) != currentDay {
            defaults.set(currentDay, forKey: Keys.dayKey)
            defaults.set(0, forKey: Keys.todayRequests)
        }
        if defaults.string(forKey: Keys.monthKey) != currentMonth {
            defaults.set(currentMonth, forKey: Keys.monthKey)
            defaults.set(0, forKey: Keys.monthRequests)
            defaults.set(0, forKey: Keys.monthTokens)
            defaults.set(0.0, forKey: Keys.monthCostEUR)
        }
    }

    private static func dayIdentifier(for date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df.string(from: date)
    }

    private static func monthIdentifier(for date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM"
        return df.string(from: date)
    }
}
