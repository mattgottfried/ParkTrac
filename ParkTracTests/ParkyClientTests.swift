import XCTest
@testable import ParkTrac

final class ParkyClientTests: XCTestCase {
    func testReliabilitySummary() {
        let r = RideReliability(rideId: "x", uptimePct: 89.07, outagesPerDay: 0.47, averageOutageMinutes: 23,
                                longestOutageMinutes: 90, daysObserved: 30)
        XCTAssertEqual(r.summary, "Up 89% · about 3 outages a week · usually back in ~25 min")
        let solid = RideReliability(rideId: "y", uptimePct: 99.6, outagesPerDay: 0, averageOutageMinutes: nil,
                                    longestOutageMinutes: nil, daysObserved: 30)
        XCTAssertEqual(solid.summary, "Up 100% · no outages lately")
        let flaky = RideReliability(rideId: "z", uptimePct: 80, outagesPerDay: 2.1, averageOutageMinutes: 115.6,
                                    longestOutageMinutes: 300, daysObserved: 30)
        XCTAssertEqual(flaky.backText, "usually back in ~1.9 hr")
    }

    func testConditionsHeadsUp() {
        func c(_ risk: String, storm: Bool = false) -> ParkConditions {
            ParkConditions(weather: .init(summary: nil, temperatureF: nil, feelsLikeF: nil, precipitationChance: nil,
                                          lightningRisk: risk, thunderstormAlert: storm, severeAlert: false, alerts: []))
        }
        XCTAssertNil(c("low").headsUp)
        XCTAssertFalse(c("moderate").avoidOutdoorNow)
        XCTAssertTrue(c("high").avoidOutdoorNow)
        XCTAssertEqual(c("none", storm: true).headsUp, "Thunderstorm alert")
        XCTAssertNil(ParkConditions(weather: nil).headsUp)
    }

    func testTicketPricesByPark() {
        let p = TicketPrices(date: "2027-03-06", prices: ["epic-universe": 184.99, "universal-studios-florida": 164.99,
                                                          "magic-kingdom": 209], parkToPark: 219.99)
        XCTAssertEqual(p.price(for: UniversalPark.epicUniverse), 184.99)
        XCTAssertEqual(p.price(for: UniversalPark.studiosOrIOA), 164.99)
        XCTAssertEqual(p.price(for: UniversalPark.parkToPark), 219.99)
        XCTAssertNil(p.price(for: UniversalPark.volcanoBay))
        XCTAssertEqual(p.price(for: DisneyPark.magicKingdom), 209)
    }

    func testParkyPredictionsComeFirstThenHistoryThenCurve() {
        let w = RideProfile.waitsByHour(samples: [], currentWait: 30, parkCurve: [10: 1, 14: 2], predicted: [10: 12],
                                        pinCurrentHour: false)
        XCTAssertEqual(w[10], 12, "Parky's prediction wins")
        XCTAssertEqual(w[14], 60, "no prediction: park curve from the live wait")
    }

    func testEventNightWatchBecomesServerWatchUntilEndOfNight() {
        let w = EventNightWatch(event: "mickeys-very-merry-christmas-party", name: "Party", date: "2026-12-18",
                                resortKey: "walt-disney-world")
        let now = EpicDay.date("2026-12-10")!
        let out = InstantAlertsPayload.watches(ll: [], alerts: [], reopen: [], events: [w], accessPass: { _ in nil }, now: now)
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].kind, .event)
        XCTAssertEqual(out[0].event, "mickeys-very-merry-christmas-party")
        XCTAssertEqual(out[0].resortKey, "walt-disney-world")
        XCTAssertEqual(out[0].parkId, "parky:walt-disney-world")
        // A past night isn't sent
        XCTAssertTrue(InstantAlertsPayload.watches(ll: [], alerts: [], reopen: [], events: [w], accessPass: { _ in nil },
                                                   now: EpicDay.date("2026-12-20")!).isEmpty)
    }

    func testPassPriceTextAndParkKeys() {
        XCTAssertEqual(PassPrice(product: "multi_pass", name: "Lightning Lane Multi Pass", price: 35, available: true).shortText,
                       "Multi Pass $35")
        XCTAssertEqual(PassPrice(product: "express_1_day", name: "Universal Express Pass", price: 134.99, available: false).shortText,
                       "Express Pass $134.99 (sold out)")
        XCTAssertEqual(ParkyParks.key(forParkName: "Universal Islands of Adventure"), "islands-of-adventure")
        XCTAssertNil(ParkyParks.key(forParkName: "Tokyo Disneyland"))
    }

    func testNextBusPicksEarliestUpcomingPerDestination() {
        let now = ISO8601DateFormatter().date(from: "2026-12-03T17:00:00Z")!
        let stops = [
            BusStopTimes(name: "A", routes: [
                .init(to: "Magic Kingdom Park", departsAt: "2026-12-03T17:12:00.000Z", arrivesAt: "2026-12-03T17:32:00.000Z", frequencyMinutes: 20),
                .init(to: "EPCOT", departsAt: "2026-12-03T16:50:00.000Z", arrivesAt: nil, frequencyMinutes: 20),
            ]),
            BusStopTimes(name: "B", routes: [
                .init(to: "Magic Kingdom Park", departsAt: "2026-12-03T17:05:00.000Z", arrivesAt: nil, frequencyMinutes: 20),
                .init(to: "Disney Springs", departsAt: nil, arrivesAt: nil, frequencyMinutes: nil),
            ]),
        ]
        let next = BusTimes.next(stops: stops, now: now)
        XCTAssertEqual(next.map(\.destination), ["Magic Kingdom Park"], "past EPCOT and unpredicted Springs dropped")
        XCTAssertEqual(BusTimes.line(next[0], now: now), "Magic Kingdom Park in 5 min (12:05)")
    }

    func testHotelMatchAndSummary() {
        let all = [
            HotelNight(name: "Disney's Grand Floridian Resort & Spa", night: "2026-12-06", available: true, rate: 899.4, roomType: "Standard View", roomsLeft: 2),
            HotelNight(name: "Disney's Grand Floridian Resort & Spa", night: "2026-12-05", available: false, rate: nil, roomType: nil, roomsLeft: nil),
            HotelNight(name: "The Villas at Disney's Grand Floridian Resort & Spa", night: "2026-12-05", available: true, rate: 1200, roomType: nil, roomsLeft: nil),
        ]
        let m = HotelMatch.nights(for: "Disney's Grand Floridian Resort and Spa", in: all)
        XCTAssertEqual(m.map(\.night), ["2026-12-05", "2026-12-06"], "exact name wins over the Villas")
        XCTAssertEqual(m[0].summary, "Sold out")
        XCTAssertEqual(m[1].summary, "$899 · Standard View · 2 left")
        XCTAssertEqual(HotelMatch.resort("Universal Orlando"), "uor")
        XCTAssertNil(HotelMatch.resort("Tokyo Disney Resort"))
    }

    func testJapanHiddenByDefaultFallsBackToDisney() {
        XCTAssertEqual(ParkGroup.visible(showJapan: false), [.disney, .universal, .seaworld])
        XCTAssertEqual(ParkGroup.visible(showJapan: true).count, 5)
        XCTAssertEqual(ParkGroup.visibleOrFallback(.tokyoDisney, showJapan: false), .disney)
        XCTAssertEqual(ParkGroup.visibleOrFallback(.universal, showJapan: false), .universal)
        XCTAssertEqual(ParkGroup.visibleOrFallback(.universalJapan, showJapan: true), .universalJapan)
    }

    func testUnreliableRidesAreNudgedEarlier() {
        let start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: .now)!
        let steady = PlanRide(id: "a", name: "Steady", parkName: "P", waitByHour: [9: 20, 10: 20, 11: 20, 12: 20])
        var flaky = PlanRide(id: "b", name: "Flaky", parkName: "P", waitByHour: [9: 25, 10: 25, 11: 25, 12: 25])
        let plain = DayPlanBuilder.build(rides: [steady, flaky], fixed: [], start: start, end: nil)
        XCTAssertEqual(plain.stops.first?.rideId, "a", "shorter wait first when both are reliable")
        flaky.outagesPerDay = 2.5
        let nudged = DayPlanBuilder.build(rides: [steady, flaky], fixed: [], start: start, end: nil)
        XCTAssertEqual(nudged.stops.first?.rideId, "b", "breaks down a lot: do it first")
        XCTAssertEqual(DayPlanBuilder.reliabilityNudge(outagesPerDay: 10), DayPlanBuilder.maxReliabilityNudge)
    }
}
