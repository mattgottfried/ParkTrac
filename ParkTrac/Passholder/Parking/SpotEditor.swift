import CoreLocation
import MapKit
import SwiftUI

/// Where you parked, as the log form and My Car both fill it in: GPS finds the section and row,
/// and you can change either, on the picture or in the menus.
@MainActor @Observable
final class SpotEditor {
    enum Source: Equatable { case lotMap, savedSpots, garage }

    let resort: ParkGroup
    let lots: [ParkingLot]
    private(set) var lotName = ""
    private(set) var sectionName = ""
    /// A garage's floor, when the section or the number doesn't say it
    private(set) var level: Int?
    /// Picked, or typed where the lot has no list
    var row = ""
    /// Which of the lot's garages the picture shows
    private(set) var garageName = ""
    private(set) var fix: CLLocation?
    private(set) var source: Source?
    private(set) var isLocating = false
    /// For lots without a drawing, where GPS can't be checked against anything
    var usesLocation = false
    /// You've picked something, so GPS no longer fills it in
    private(set) var isTouched = false

    @ObservationIgnored private let parking: ParkingService
    @ObservationIgnored private let defaults: UserDefaults

    init(resort: ParkGroup, parking: ParkingService = .shared, defaults: UserDefaults = .standard) {
        self.resort = resort
        self.parking = parking
        self.defaults = defaults
        lots = ParkingLots.lots(for: resort)
        if let saved = parking.spot(for: resort)?.details, !saved.isEmpty {
            load(saved)
        } else {
            let last = defaults.string(forKey: lastLotKey) ?? ""
            lotName = lots.contains { $0.name == last } ? last : lots.count == 1 ? lots[0].name : ""
        }
    }

    private var lastLotKey: String { "lastParkingLot_\(RideMetadata.normalize(resort.rawValue))" }

    // MARK: What's picked

    var lot: ParkingLot? { lots.first { $0.name == lotName } }
    var map: LotMap? { LotMap.named(lotName) }
    var garages: [Garage] { lot.map(Garage.all) ?? [] }

    /// The garage your section is in, else the one you're in or looked at last
    var garage: Garage? {
        let garages = garages
        return garages.first { $0.floors.contains { $0.blocks.contains { $0.section == sectionName } } }
            ?? garages.first { $0.name == garageName } ?? garages.first
    }

    /// The section's rows: only the floor's, once you've tapped one
    var rows: [String] {
        guard let lot else { return [] }
        let all = lot.rows(for: lot.groups.isEmpty ? nil : sectionName)
        guard let level, lot.levels == nil else { return all }
        return all.filter { Garage.level($0) == level }
    }

    var details: ParkingDetails {
        guard let lot else { return .empty }
        let row = row.trimmingCharacters(in: .whitespaces)
        // The number on a garage's sign already says the floor
        let isSaid = lot.levels == nil && (!row.isEmpty || garage?.floors.filter { $0.blocks.contains { $0.section == sectionName } }.count == 1)
        return ParkingDetails(lot: lot.name, section: lot.allSections.contains(sectionName) ? sectionName : nil,
                              level: isSaid ? nil : level, row: row).normalized
    }

    /// Something beyond the lot's name
    var hasPick: Bool { !details.locationText.isEmpty }

    func load(_ d: ParkingDetails) {
        lotName = d.lot ?? ""
        sectionName = d.section ?? ""
        level = d.level
        row = d.row ?? ""
    }

    func pick(lot name: String) {
        guard name != lotName else { return }
        isTouched = true
        setLot(name)
    }

    private func setLot(_ name: String) {
        lotName = name
        sectionName = ""
        level = nil
        row = ""
        source = nil
        defaults.set(name, forKey: lastLotKey)
    }

    func pick(section name: String, row: String? = nil) {
        isTouched = true
        if name != sectionName {
            sectionName = name
            if lot?.levels == nil { level = nil }
            self.row = ""
        }
        if let row { self.row = row }
        if let garage { garageName = garage.name }
    }

    func pick(row: String) {
        isTouched = true
        self.row = row
    }

    func pick(level: Int?) {
        isTouched = true
        self.level = level
    }

    func pick(_ floor: Garage.Floor, _ block: Garage.Block) {
        pick(section: block.section)
        level = floor.level
        if lot?.levels == nil, !row.isEmpty, !block.rows.contains(row) { row = "" }
    }

    func show(garage name: String) {
        guard name != garage?.name else { return }
        isTouched = true
        garageName = name
        level = nil
        row = ""
        // At Disney Springs a garage is the section itself
        sectionName = lot?.levels != nil ? name : ""
    }

    // MARK: GPS

    /// Worth trusting for a row: a fix good to a street or a whole neighborhood isn't
    static let precision: CLLocationAccuracy = 100

    /// Finds you, and fills in what you haven't picked yourself.
    /// - Parameter mayAsk: whether iOS may ask for permission now
    func locate(mayAsk: Bool) async {
        guard !isLocating else { return }
        let status = CLLocationManager().authorizationStatus
        guard mayAsk || status == .authorizedWhenInUse || status == .authorizedAlways else { return }
        isLocating = true
        // Everyone's row positions can take a while without a good signal: they don't hold up the first guess
        async let shared: Void = parking.refreshShared(resort: resort)
        let found = try? await PreciseLocator().locate(timeout: 6)
        isLocating = false
        guard let found else { return }
        let inside = await Self.isInsideAPark(found.coordinate, resort: resort)
        withAnimation(.easeInOut(duration: 0.3)) { apply(found, isInsideAPark: inside) }
        await shared
        if fix == found { withAnimation(.easeInOut(duration: 0.3)) { apply(found, isInsideAPark: inside) } }
    }

    /// Takes a fix, whatever found it
    func apply(_ found: CLLocation, isInsideAPark: Bool, samples: [ParkingSample]? = nil) {
        guard found.horizontalAccuracy >= 0, found.horizontalAccuracy <= Self.precision else { return }
        fix = found
        usesLocation = !isInsideAPark
        guard !isTouched else { return }
        if let garage = Garage.at(found.coordinate, in: lots) {
            if lotName != garage.lot { setLot(garage.lot) }
            garageName = garage.name
            if lot?.levels != nil { sectionName = garage.name }
            source = .garage
            return
        }
        let result = ParkingGuess.guess(at: found.coordinate, lots: lots, samples: samples ?? parking.allSamples(for: resort))
        guard let lot = result.lot ?? nearestLot(to: found.coordinate) else { return }
        if lotName != lot { setLot(lot) }
        sectionName = result.section ?? ""
        row = result.row.flatMap { rows.contains($0) ? $0 : nil } ?? ""
        source = result.section == nil ? nil : result.fromMap ? .lotMap : .savedSpots
    }

    /// Not on a mapped section: the lot of the park you're at
    private func nearestLot(to c: CLLocationCoordinate2D) -> String? {
        lots.compactMap { lot in ParkingLots.park(of: lot.name).map { (lot.name, ParkingGeometry.meters(c, $0)) } }
            .filter { $0.1 <= 1000 }.min { $0.1 < $1.1 }?.0
    }

    /// Inside the gates you've left the car behind
    private static func isInsideAPark(_ c: CLLocationCoordinate2D, resort: ParkGroup) async -> Bool {
        let point = MKMapPoint(c)
        return await ParkArt.all.value.contains { art in
            guard art.resort == resort, !art.isBackdrop else { return false }
            let middle = MKMapPoint(art.center)
            return art.park.contains(CGPoint(x: (point.x - middle.x) / art.unit.width, y: (point.y - middle.y) / art.unit.height), using: .evenOdd)
        }
    }

    // MARK: Saving

    /// Lots with nothing to check a fix against ask whether you're at the car
    var asksAboutLocation: Bool { fix != nil && map == nil && garages.isEmpty }

    /// The fix, unless it can't be the car's: you can pick your row from memory, far away from it
    /// - Parameter isAtCar: you've said you're saving it where you stand
    func coordinate(isAtCar: Bool) -> CLLocationCoordinate2D? {
        guard let c = fix?.coordinate else { return nil }
        if let map {
            if map.section(sectionName) != nil { return map.isNear(c, section: sectionName) ? c : nil }
            return map.isNear(c) || (isAtCar && !hasPick) ? c : nil
        }
        if !garages.isEmpty { return Garage.at(c, in: lots)?.lot == lotName || (isAtCar && !hasPick) ? c : nil }
        return usesLocation ? c : nil
    }

    /// There's a spot here that isn't the one already saved
    func isWorthSaving(isAtCar: Bool = false) -> Bool {
        if let saved = parking.spot(for: resort) { return hasPick && details != saved.details.normalized }
        return hasPick || coordinate(isAtCar: isAtCar) != nil
    }

    /// - Returns: what was there before, for undo
    @discardableResult
    func save(note: String? = nil, isAtCar: Bool = false) -> ParkingSpot? {
        let before = parking.spot(for: resort), c = coordinate(isAtCar: isAtCar)
        // Without a pick, a fix from somewhere else says nothing about this lot
        let isHere = hasPick || (c.map { map?.isNear($0) ?? (garages.isEmpty || Garage.at($0, in: lots) != nil) } ?? false)
        parking.save(coordinate: c, note: note ?? before?.note ?? "", details: isHere ? details : .empty, resort: resort)
        return before
    }
}
