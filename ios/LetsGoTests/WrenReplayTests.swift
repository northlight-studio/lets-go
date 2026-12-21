import Testing
import Foundation
import CoreLocation
@testable import LetsGo

/// A synthetic replay of the decision at the top of the nearby list. No UI, writes or network.
/// For the old release copy only this file onto 580c2b8 and set WREN_BASELINE (see README).
@Suite("Wren replay")
struct WrenReplayTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let here = CLLocationCoordinate2D(latitude: 37.76, longitude: -122.42)

    func event(_ name: String, _ start: Int, _ end: Int, _ east: Double = 320,
               joined: Bool = false, category: Genre = .music) -> Gathering {
        let g = Gathering(title: name, category: category, placeName: "Fixture",
                          coordinate: here.offset(east: east, north: 0),
                          start: now.addingTimeInterval(Double(start * 60)),
                          end: now.addingTimeInterval(Double(end * 60)), hostName: "Fixture")
        g.isJoined = joined
        return g
    }

    struct Result {
        var picks: [String]
        var advice: String?
        var memory: [String]
        var taste: Taste
    }

    func run(_ events: [Gathering], _ plus: [Candidate] = [], notes: [TasteNote] = [],
             orders: [Order] = [], kitchens: [Kitchen] = [], offset: Int = 0,
             hereIsKnown: Bool = true, boost: String = "") -> Result {
        let at = now.addingTimeInterval(Double(offset * 60))
        let all = Nearby.candidates(gatherings: events, kitchens: kitchens, from: here, now: at) + plus
        let scores = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.title == boost ? 1.0 : 0.0) })
        #if WREN_BASELINE
        // Old feed sent titles for both RSVPs and check-ins and used the unadjusted phone ranking.
        let taste = Nearby.taste(notes: notes, gatherings: events, kitchens: kitchens)
        let history = events.filter { $0.isJoined || $0.checkedInAt != nil }.sorted { $0.start > $1.start }.map(\.title)
        let picks = RightNow.picks(all, now: at, taste: taste, fits: scores)
        return Result(picks: picks.map(\.title), advice: nil,
                      memory: RightNow.body(for: [], localTime: "", notes: [], wentTo: history).wentTo, taste: taste)
        #else
        let taste = Nearby.taste(notes: notes, gatherings: events, kitchens: kitchens, now: at)
        let history = taste.profile.wentTo
        let window = WrenWindow(all: all, orders: orders, now: at, here: hereIsKnown ? here : nil)
        let result = window.decide(taste: taste, fits: scores)
        return Result(picks: result.picks.map(\.title), advice: result.cue?.kind.rawValue,
                      memory: RightNow.body(for: [], localTime: "", notes: [], wentTo: history).wentTo, taste: taste)
        #endif
    }

    func score(_ id: String, _ passed: Bool) {
        print("WREN-REPLAY \(id) \(passed ? 1 : 0)")
        #if !WREN_BASELINE
        #expect(passed, "\(id)")
        #endif
    }

    @Test func ordinaryListAndTravel() {
        let full = event("Full", 20, 60)
        full.capacity = 3
        full.othersGoing = 3
        let short = event("Brief", -65, 3, 800)
        let live = event("Live", -10, 60)
        score("basic.ended", run([event("Done", -100, -1)]).picks.isEmpty)
        score("basic.full", run([full], boost: "Full").picks.isEmpty)
        score("basic.later", run([event("Future", 200, 300)]).picks.isEmpty)
        score("basic.live", run([live]).picks == ["Live"])
        score("basic.noInterruption", run([live]).advice == nil)
        score("travel.beforeArrival", run([short], boost: "Brief").picks.isEmpty)
        score("travel.barelyOneMinute", run([event("Thin", -50, 11, 800)]).picks.isEmpty)
        score("travel.goodLiveTime", run([event("Good", -50, 40, 800)]).picks == ["Good"])
        score("travel.tooFar", run([event("Far", 50, 120, 5200)], boost: "Far").picks.isEmpty)
        score("travel.noResurrection", run([short, live], boost: "Brief").picks == ["Live"])
        let supper = Candidate(id: UUID(), kind: .supper, title: "Meal", category: .food,
                               start: now.addingTimeInterval(120), end: now.addingTimeInterval(7200), meters: 800)
        score("travel.lateForSupper", run([], [supper]).picks.isEmpty)
    }

    @Test func aPromiseChangesTheChoice() {
        let anchor = event("Anchor", 60, 105, 800, joined: true)
        let other = event("Overlap", 20, 70, 100)
        let fits = event("Fits", 15, 40, 600)
        let detour = event("Detour", 20, 50, -1200)
        score("promise.alreadyJoined", run([anchor]).picks.isEmpty)
        score("promise.overlap", !run([anchor, other], boost: "Overlap").picks.contains("Overlap"))
        score("promise.secondLeg", !run([detour, anchor], boost: "Detour").picks.contains("Detour"))
        score("promise.betterAlternative", run([anchor, other, fits], boost: "Overlap").picks.first == "Fits")
        score("promise.gap", run([anchor, fits]).advice == "gap")
        score("promise.noGapWhenAlone", run([fits]).advice == nil)
        score("promise.locationUnknown", run([anchor, fits], hereIsKnown: false).advice == nil)
        score("promise.busyNow", run([event("Busy", -5, 65, joined: true), other]).picks.isEmpty)
        anchor.capacity = 1
        score("promise.fullStillCounts", !run([anchor, other]).picks.contains("Overlap"))
        anchor.isJoined = false
        score("promise.withdrawn", run([anchor, other], boost: "Overlap").picks.first == "Overlap")
    }

    @Test func changesOverTime() {
        let anchor = event("Anchor", 60, 105, 800, joined: true)
        let pair = [anchor, event("Overlap", 90, 140, 900, joined: true)]
        score("timing.conflict", run(pair).advice == "conflict")
        score("timing.walkConflict", run([anchor, event("Too far", 112, 150, -1200, joined: true)]).advice == "conflict")
        score("timing.safeTransfer", run([anchor, event("Easy", 125, 150, 900, joined: true)]).advice == nil)
        score("timing.noLocationGuess", run([anchor], offset: 48, hereIsKnown: false).advice == nil)
        score("timing.early", run([anchor], offset: 10).advice == nil)
        score("timing.due", run([anchor], offset: 48).advice == "departure")
        score("timing.late", run([anchor], offset: 55).advice == "late")
        score("timing.liveNoInvention", run([anchor], offset: 69).advice == nil)
        score("timing.expired", run([anchor], offset: 120).advice == nil)
        anchor.start = now.addingTimeInterval(140 * 60)
        anchor.end = now.addingTimeInterval(190 * 60)
        score("timing.movedLater", run([anchor], offset: 48).advice == nil)
    }

    @Test func pickups() {
        let slot = Order(pickupAt: now.addingTimeInterval(50 * 60), lines: [], eatOnPorch: false)
        slot.exactLatitude = here.latitude
        slot.exactLongitude = here.longitude
        let near = event("Near", 12, 30)
        let clash = event("Clash", 20, 80)
        score("pickup.conflict", run([clash], orders: [slot]).picks.isEmpty)
        score("pickup.gap", run([near], orders: [slot]).advice == "gap")
        slot.payment = .refunded
        score("pickup.refunded", run([clash], orders: [slot]).picks == ["Clash"])
        slot.payment = .paid
        slot.status = .pickedUp
        score("pickup.done", run([clash], orders: [slot]).picks == ["Clash"])
        let kitchen = Kitchen(name: "Batch", cookName: "", cuisine: "", story: "", coordinate: here, pickupNote: "")
        let drop = Drop(start: now.addingTimeInterval(10 * 60), end: now.addingTimeInterval(70 * 60), total: 4)
        kitchen.drops = [drop]
        drop.fullSlots = drop.slots
        score("pickup.slotsFull", run([], kitchens: [kitchen]).picks.isEmpty)
        drop.fullSlots = []
        score("pickup.slotOpen", run([], kitchens: [kitchen]).picks == ["Batch"])
    }

    @Test func preferencesAcrossWeeks() {
        func visit(_ name: String, _ genre: Genre, _ daysAgo: Int) -> Gathering {
            let g = event(name, -daysAgo * 1440, -daysAgo * 1440 + 60, joined: true, category: genre)
            g.checkedInAt = g.start
            return g
        }
        let old = (0..<9).map { visit("Old \($0)", .play, 100 + $0) }
        let recent = (1...3).map { visit("New \($0)", .music, $0 * 7) }
        let booked = event("Later", 200, 250, joined: true, category: .play)
        let noRecord = event("Past", -200, -100, joined: true, category: .play)
        let hidden = TasteNote(key: "into:music", text: "Music", category: .music)
        hidden.isHidden = true
        score("memory.rsvp", run([booked]).memory.isEmpty)
        score("memory.unverified", run([noRecord]).memory.isEmpty)
        score("memory.attended", run(recent).memory == ["New 1", "New 2", "New 3"])
        score("memory.forgotten", run(recent, notes: [hidden]).memory.isEmpty)
        score("memory.hiddenWeight", run(recent, notes: [hidden]).taste.weight(.music) == 0)
        let change = run(old + recent)
        score("memory.newHabit", change.taste.weight(.music) > change.taste.weight(.play))
        let duplicates = (0..<8).map { visit("Same \($0)", .play, 2) }
        let repeated = run(duplicates + recent)
        score("memory.oneDay", repeated.taste.weight(.music) > repeated.taste.weight(.play))
        let asked = run(recent + (0..<15).map { _ in event("Booked", 200, 250, joined: true, category: .play) })
        score("memory.fifteenRSVPs", asked.taste.weight(.music) > asked.taste.weight(.play))
        let bad = visit("Ahead", .move, -2)
        score("memory.futureCheck", run([bad]).memory.isEmpty)
    }
}
