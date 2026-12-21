import CoreLocation
import Foundation
import Testing
@testable import LetsGo

@Suite("Wren boundaries")
struct WrenLimitsTests {
    let fixture = WrenReplayTests()

    @Test func transfers() {
        let first = fixture.event("First", 60, 90, 400, joined: true)
        let second = fixture.event("Second", 90, 120, 400, joined: true)
        #expect(fixture.run([first, second]).advice == nil)
        first.checkedInAt = fixture.now
        #expect(fixture.run([first], offset: 54).advice == nil)
        let far = fixture.event("Other city", 50, 100, 200_000, joined: true)
        #expect(fixture.run([far]).advice == nil)
    }

    @Test func supperStatus() {
        let f = SupperTests()
        let start = fixture.now.addingTimeInterval(60 * 60)
        func seat(_ status: SeatStatus, _ payment: SeatPayment) -> Candidate {
            Candidate(f.supper(start: start, seat: f.seat(status, payment)), from: fixture.here, now: fixture.now)
        }
        let conflict = fixture.event("Other", 20, 80)
        #expect(fixture.run([conflict], [seat(.accepted, .paid)]).picks.isEmpty)
        #expect(fixture.run([conflict], [seat(.accepted, .atDoor)]).picks.isEmpty)
        #expect(fixture.run([conflict], [seat(.asked, .none)]).picks == ["Other"])
        #expect(fixture.run([conflict], [seat(.declined, .none)]).picks == ["Other"])
    }

    @Test func savedOuting() {
        let event = fixture.event("Anchor", 110, 180, 800, joined: true)
        let other = fixture.event("Other", 5, 65)
        let here = fixture.here
        let early = Plan.Stop(kind: .outside, title: "Park", note: "", start: fixture.now.addingTimeInterval(30 * 60),
                              genre: .move, latitude: here.latitude, longitude: here.longitude)
        let last = Plan.Stop(kind: .event, title: event.title, note: "", start: event.start, genre: .music,
                             latitude: event.latitude, longitude: event.longitude, gatheringID: event.id)
        let plan = SavedPlan(Plan(day: fixture.now, title: "Outing", dayLine: "", friendIDs: [],
                                  stops: [early, last], legs: [], checks: [], reply: "", note: ""), request: "")
        func result() -> WrenWindow.Decision {
            let all = Nearby.candidates(gatherings: [event, other], kitchens: [], from: here, now: fixture.now)
            return WrenWindow(all: all, orders: [], now: fixture.now, here: here, saved: [plan]).decide(taste: Taste(), fits: [:])
        }
        #expect(result().cue?.id == other.id)
        plan.confirmed = true
        #expect(result().picks.isEmpty)
        event.isJoined = false
        #expect(result().picks.contains { $0.id == other.id })
    }

    /// Vary lead time, duration, and direction independently of fit. Simulate the two
    /// walks separately from the scheduler, including a slower pace it doesn't know about.
    @Test func walkingSweep() {
        var tested = 0, old = 0, offered = 0
        var nominal = 0, oldMiss = 0, miss = 0, slowMiss = 0, delayed = 0
        for lead in stride(from: 20, through: 100, by: 10) {
            let anchor = fixture.event("Anchor", lead, lead + 30, 800, joined: true)
            for end in stride(from: 15, through: 90, by: 5) {
                for east in [-800, -400, 0, 400, 800] {
                    tested += 1
                    let extra = fixture.event("Option", 5, end, Double(east))
                    let all = Nearby.candidates(gatherings: [anchor, extra], kitchens: [], from: fixture.here, now: fixture.now)
                    let scores = [extra.id: 1.0]
                    let list = RightNow.picks(all, now: fixture.now, taste: Taste(), fits: scores)
                    let window = WrenWindow(all: all, orders: [], now: fixture.now, here: fixture.here)
                    let next = window.decide(taste: Taste(), fits: scores)
                    func fits(_ pace: Double, waiting: Int = 0) -> Bool {
                        let first = Int(ceil(abs(Double(east)) / pace))
                        let onward = Int(ceil(Double(800 - east) / pace))
                        return max(5, first + waiting) + 10 <= end && end + onward + waiting <= lead
                    }
                    if fits(80) { nominal += 1 }
                    if list.first?.id == extra.id {
                        old += 1
                        if !fits(80) { oldMiss += 1 }
                    }
                    if next.cue?.id == extra.id {
                        offered += 1
                        if !fits(80) { miss += 1 }
                        if !fits(60) { slowMiss += 1 }
                        if !fits(60, waiting: 2) { delayed += 1 }
                    }
                }
            }
        }
        print("WREN-STRESS n=\(tested) nominal=\(nominal) raw=\(old) rawMiss=\(oldMiss) offers=\(offered) miss=\(miss) slowMiss=\(slowMiss) delayed=\(delayed)")
        #expect(tested == 720)
        #expect(miss == 0)
        #expect(offered * 4 >= nominal * 3)
    }
}
