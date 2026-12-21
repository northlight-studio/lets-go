import CoreLocation
import Foundation

/// The next real commitment sets the limit for a new suggestion. This is a read of the current
/// store on the phone. It cannot reserve, invite, push, or pass the user's itinerary to the server.
struct WrenWindow {
    struct Cue {
        enum Kind: String { case gap, departure, late, conflict }
        let kind: Kind
        let title: String
        let detail: String
        /// The event, supper, kitchen or private order whose detail the tap opens.
        let id: UUID
    }

    struct Decision {
        var picks: [Candidate] = []
        var cue: Cue?
    }

    private struct Commitment {
        let id: UUID
        let title: String
        let start: Date
        let end: Date
        let position: CLLocationCoordinate2D?
        let checkedIn: Bool
    }

    private struct Stop {
        let candidate: Candidate
        let start: Date
        let end: Date
        let onward: Int
    }

    // An estimate from distance, never a directions ETA. Leave five minutes for getting in and out.
    static let buffer = 5
    private let now: Date
    private let here: CLLocationCoordinate2D?
    private let plans: [Commitment]
    private let choices: [Candidate]
    private let reservedKitchens: Set<UUID>

    init(all: [Candidate], orders: [Order], now: Date, here: CLLocationCoordinate2D?, saved: [SavedPlan] = []) {
        self.now = now
        self.here = here
        choices = all
        let pickups = orders.filter {
            $0.status == .reserved && ($0.payment == .paid || $0.payment == .atPickup)
                && $0.pickupAt.addingTimeInterval(BatchSlots.length) > now
        }
        reservedKitchens = Set(pickups.compactMap { $0.kitchen?.id })
        var commitments = all.filter { $0.isJoined && $0.end > now && $0.end > $0.start }.map {
            Commitment(id: $0.id, title: $0.title, start: $0.start, end: $0.end,
                       position: CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon), checkedIn: $0.checkedIn)
        } + pickups.map {
            Commitment(id: $0.id, title: "Your pickup", start: $0.pickupAt,
                       end: $0.pickupAt.addingTimeInterval(BatchSlots.length),
                       position: $0.exactCoordinate ?? $0.kitchen?.coordinate, checkedIn: false)
        }
        // A confirmed outing can begin well before its final event. Respect the earlier
        // stops on the planner's 15-minute grid, without counting the same receipt twice.
        let active = Set(commitments.map(\.id))
        for plan in saved where plan.confirmed {
            guard let anchor = plan.event?.gatheringID, active.contains(anchor) else { continue }
            for stop in plan.stops where stop.kind != .event && !stop.isSample {
                let end = stop.start.addingTimeInterval(BatchSlots.length)
                guard end > now else { continue }
                if let kitchen = stop.kitchenID,
                   pickups.contains(where: { $0.kitchen?.id == kitchen && $0.pickupAt == stop.start }) { continue }
                commitments.append(Commitment(id: plan.id, title: stop.title, start: stop.start, end: end,
                                              position: stop.coordinate, checkedIn: false))
            }
        }
        plans = commitments.sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
    }

    private func minutes(_ value: Int) -> TimeInterval { Double(value) * 60 }
    // Reserve up to another five minutes on a 20-minute walk. This is slack for
    // the first leg like the transfer buffer below, not a promise of route accuracy.
    private func arrivalAllowance(_ walk: Int) -> Int {
        walk + Int(ceil(Double(walk) / 4))
    }

    private func clock(_ date: Date) -> String { HomeLine.clock(date) }

    /// A meaningful visit must fit *before* the next plan, including the onward walk. The
    /// whole map remains browsable, including the listings which this check leaves out.
    private func stop(_ item: Candidate, before next: Commitment?) -> Stop? {
        guard !item.isJoined, item.canSuggest, !reservedKitchens.contains(item.id),
              item.end > max(item.start, now), item.start.timeIntervalSince(now) <= Picks.horizon,
              item.spotsLeft != 0, item.dropLeft != 0, item.walkMinutes <= 20 else { return nil }
        let arrival = now.addingTimeInterval(minutes(arrivalAllowance(item.walkMinutes)))
        var start = max(arrival, item.start)
        var end = item.end
        switch item.kind {
        case .drop:
            // No claim that a slot is held. Allow for the approximate public kitchen pin.
            guard let slot = item.pickupSlots.first(where: {
                $0 >= arrival.addingTimeInterval(minutes(Self.buffer)) && $0.addingTimeInterval(BatchSlots.length) <= item.end
            }) else { return nil }
            start = slot
            end = slot.addingTimeInterval(BatchSlots.length)
        case .supper:
            guard arrival.addingTimeInterval(minutes(Self.buffer)) <= item.start else { return nil }
        case .gathering:
            // A recently started event can still be useful. Don't suggest arriving as it ends.
            guard end.timeIntervalSince(start) >= minutes(10) else { return nil }
        }
        var onward = 0
        // Also protect plans outside the three-hour view if a long listing would run into them.
        if let next, next.start.timeIntervalSince(end) < minutes(20 + Self.buffer) || next.start.timeIntervalSince(now) <= Picks.horizon {
            guard here != nil, let destination = next.position else { return nil }
            let origin = CLLocationCoordinate2D(latitude: item.lat, longitude: item.lon)
            onward = Walk.minutes(origin.distance(to: destination))
            guard onward <= 20, end.addingTimeInterval(minutes(onward + Self.buffer)) <= next.start else { return nil }
        }
        return Stop(candidate: item, start: start, end: end, onward: onward)
    }

    private func warning(_ first: Commitment) -> Cue? {
        if plans.count > 1 {
            let second = plans[1]
            if second.start.timeIntervalSince(now) <= Picks.horizon {
                if second.start < first.end {
                    return Cue(kind: .conflict, title: "Two plans overlap",
                               detail: "\(first.title) ends at \(clock(first.end)). \(second.title) starts at \(clock(second.start)).",
                               id: second.id)
                }
                if let a = first.position, let b = second.position {
                    let gap = Int(second.start.timeIntervalSince(first.end) / 60)
                    let distance = a.distance(to: b)
                    let walk = Walk.minutes(distance)
                    if gap < walk && distance > 50 && walk <= 30 {
                        return Cue(kind: .conflict, title: "A tight walk between plans",
                                   detail: "\(first.title) to \(second.title) is about a \(walk)-minute walk. You have \(gap) minutes between them.",
                                   id: second.id)
                    }
                }
            }
        }
        guard !first.checkedIn, first.start > now, let here, let position = first.position else { return nil }
        let distance = here.distance(to: position)
        guard distance > 100 else { return nil }
        let walk = Walk.minutes(distance)
        guard walk <= 30 else { return nil }
        let leave = first.start.addingTimeInterval(-minutes(walk))
        guard leave.timeIntervalSince(now) <= minutes(Self.buffer) else { return nil }
        if leave < now {
            return Cue(kind: .late, title: "Check the route",
                       detail: "\(first.title) starts at \(clock(first.start)). The estimated \(walk)-minute walk would put you there after the start.",
                       id: first.id)
        }
        return Cue(kind: .departure, title: "Time to head out",
                   detail: "\(first.title) starts at \(clock(first.start)). Allow about \(walk) minutes to walk there.",
                   id: first.id)
    }

    func decide(taste: Taste, fits: [UUID: Double]) -> Decision {
        let next = plans.first
        if let next, next.start.timeIntervalSince(now) <= Picks.horizon {
            if let cue = warning(next) { return Decision(cue: cue) }
            if next.start <= now || next.checkedIn { return Decision() }
        }
        let possible = choices.compactMap { stop($0, before: next) }
        let picks = RightNow.picks(possible.map(\.candidate), now: now, taste: taste, fits: fits)
        guard let next, next.start.timeIntervalSince(now) <= Picks.horizon, let item = picks.first,
              let match = possible.first(where: { $0.candidate.id == item.id }) else { return Decision(picks: picks) }
        let margin = Int(next.start.timeIntervalSince(match.end) / 60) - match.onward
        let timing = item.kind == .drop ? "Check the \(clock(match.start)) pickup slot." : "It ends at \(clock(match.end))."
        let destination = next.title == "Your pickup" ? "your pickup" : next.title
        let detail = "About \(item.walkMinutes) min away. \(timing) Walk \(match.onward) min to \(destination) and you’d have about \(margin) min to spare."
        return Decision(picks: picks, cue: Cue(kind: .gap, title: item.title, detail: detail, id: item.id))
    }
}
