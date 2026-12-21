import Foundation

/// RSVPs describe the future. Only check-ins and completed pickups are evidence of a visit.
/// Count each kind once per local day, even after multiple imports. Deleting an interest
/// removes the matching observations from both the local ranking and the server's context.
struct Taste: Sendable {
    struct Profile: Equatable, Sendable {
        var notes: [String] = []
        var wentTo: [String] = []
    }

    var profile = Profile()
    var weights: [Genre: Double] = [:]
    var recentDays: [Genre: Int] = [:]

    func weight(_ category: Genre) -> Double { weights[category] ?? 0 }

    private struct Visit: Hashable {
        let category: Genre
        let day: Date
    }

    private static func excluded(_ notes: [TasteNote]) -> Set<Genre> {
        Set(notes.filter(\.isHidden).compactMap(\.category))
    }

    static func attended(gatherings: [Gathering], notes: [TasteNote], now: Date) -> [Gathering] {
        let ignored = excluded(notes)
        var seen = Set<Visit>()
        let calendar = Calendar.current
        return gatherings
            .filter { g in
                guard let at = g.checkedInAt, !g.isSample, !ignored.contains(g.category) else { return false }
                return at <= now && at >= now.addingTimeInterval(-180 * 86400)
            }
            .sorted { ($0.checkedInAt ?? .distantPast, $0.id.uuidString) > ($1.checkedInAt ?? .distantPast, $1.id.uuidString) }
            .filter {
                guard let at = $0.checkedInAt else { return false }
                return seen.insert(Visit(category: $0.category, day: calendar.startOfDay(for: at))).inserted
            }
    }

    static func learned(notes: [TasteNote], gatherings: [Gathering], kitchens: [Kitchen], now: Date) -> Taste {
        let ignored = excluded(notes)
        var raw: [Genre: Double] = [:]
        var recent: [Genre: Int] = [:]
        // A visible, self-inspectable taste note is a weak prior. Never describe it as attendance.
        for category in Set(notes.filter { !$0.isHidden }.compactMap(\.category)).subtracting(ignored) {
            raw[category] = 0.25
        }

        let calendar = Calendar.current
        var visits = Set<Visit>()
        let attendance = attended(gatherings: gatherings, notes: notes, now: now)
        for g in attendance {
            if let at = g.checkedInAt {
                visits.insert(Visit(category: g.category, day: calendar.startOfDay(for: at)))
            }
        }
        if !ignored.contains(.food) {
            for kitchen in kitchens where !kitchen.isMine && !kitchen.isSample {
                for order in kitchen.orders where order.status != .reserved && order.payment.isLive && order.pickupAt <= now {
                    visits.insert(Visit(category: .food, day: calendar.startOfDay(for: order.pickupAt)))
                }
            }
        }

        let today = calendar.startOfDay(for: now)
        for visit in visits {
            let age = calendar.dateComponents([.day], from: visit.day, to: today).day ?? 0
            guard age >= 0, age < 180 else { continue }
            raw[visit.category, default: 0] += pow(0.5, Double(age) / 28)
            if age < 28 { recent[visit.category, default: 0] += 1 }
        }
        // One visit alone shouldn't outweigh several comparable chances elsewhere.
        let scale = max(2, raw.values.max() ?? 0)
        let visible = notes.filter { !$0.isHidden }.sorted { $0.createdAt > $1.createdAt }
        let profile = Profile(notes: visible.prefix(30).map(\.text), wentTo: attendance.prefix(20).map(\.title))
        return Taste(profile: profile, weights: raw.mapValues { $0 / scale }, recentDays: recent)
    }
}
