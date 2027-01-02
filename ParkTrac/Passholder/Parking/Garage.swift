import CoreLocation
import SwiftUI

/// A parking garage as its floors. Built from the lot's own sections, so the picture and the
/// menus can't disagree.
struct Garage: Equatable, Identifiable {
    struct Block: Equatable {
        let section: String
        /// "Shrek", without its floor's number
        let name: String
        let rows: [String]
        let tint: UInt32
        var range: String { rows.count > 1 ? "\(rows[0])–\(rows[rows.count - 1])" : "" }
    }
    struct Floor: Equatable, Identifiable {
        let level: Int
        let blocks: [Block]
        var id: Int { level }
    }

    let lot: String
    let name: String
    /// The top one first
    let floors: [Floor]
    var id: String { name }

    /// "North"
    var shortName: String { name.replacingOccurrences(of: " Garage", with: "") }

    static func all(in lot: ParkingLot) -> [Garage] {
        guard lot.isGarage else { return [] }
        // Disney Springs: every section is a garage with numbered levels
        if let levels = lot.levels {
            let tints: [UInt32] = [0xF5B36B, 0xB5D87A, 0xF2A0A0]
            return lot.groups.flatMap(\.sections).enumerated().map { index, section in
                let block = Block(section: section.name, name: "", rows: [], tint: tints[index % tints.count])
                return Garage(lot: lot.name, name: section.name, floors: levels.reversed().map { Floor(level: $0, blocks: [block]) })
            }
        }
        // CityWalk: the sign's first digit is the floor
        let tints: [UInt32] = [0xF0A9C0, 0xB9A2E6, 0xA9D08A, 0xEFD685, 0x84B8EE]
        return lot.groups.compactMap { group in
            guard let name = group.name else { return nil }
            let levels = Set(group.sections.flatMap { $0.rows.compactMap(level) }).sorted(by: >)
            let floors = levels.map { level in
                Floor(level: level, blocks: group.sections.enumerated().compactMap { index, section in
                    let rows = section.rows.filter { self.level($0) == level }
                    guard !rows.isEmpty else { return nil }
                    let plain = section.name.hasSuffix(" \(level)") ? String(section.name.dropLast(2)) : section.name
                    return Block(section: section.name, name: plain, rows: rows, tint: tints[index % tints.count])
                })
            }
            return floors.isEmpty ? nil : Garage(lot: lot.name, name: name, floors: floors)
        }
    }

    static func level(_ row: String) -> Int? { Int(row).flatMap { $0 >= 100 ? $0 / 100 : nil } }

    /// The floor these details are on, if they say
    func level(of spot: ParkingDetails) -> Int? {
        guard spot.lot == lot, let section = spot.section else { return nil }
        let own = floors.filter { $0.blocks.contains { $0.section == section } }
        if let level = spot.level, own.contains(where: { $0.level == level }) { return level }
        if let level = spot.row.flatMap(Self.level), own.contains(where: { $0.level == level }) { return level }
        return own.count == 1 ? own[0].level : nil
    }

    // MARK: Where they are

    /// From OpenStreetMap, simplified. GPS can tell which garage you're in, never which floor.
    private static let outlines: [String: [CLLocationCoordinate2D]] = {
        typealias P = CLLocationCoordinate2D
        func ring(_ points: [(Double, Double)]) -> [P] { points.map { P(latitude: $0.0, longitude: $0.1) } }
        return [
            "North Garage": ring([(28.47440, -81.45991), (28.47449, -81.46194), (28.47736, -81.46177), (28.47727, -81.45974)]),
            "South Garage": ring([(28.47048, -81.46178), (28.47124, -81.46364), (28.47225, -81.46322), (28.47375, -81.46216), (28.47294, -81.46034)]),
            "Orange Garage": ring([(28.36795, -81.52006), (28.36875, -81.52236), (28.36964, -81.52196), (28.36884, -81.51966)]),
            "Lime Garage": ring([(28.36902, -81.51590), (28.36953, -81.51651), (28.37054, -81.51527), (28.37071, -81.51480), (28.37032, -81.51437)]),
            "Grapefruit Garage": ring([(28.36750, -81.51490), (28.36819, -81.51563), (28.36951, -81.51405), (28.36890, -81.51336)]),
        ]
    }()

    /// The one you're in, or right beside
    static func at(_ c: CLLocationCoordinate2D, in lots: [ParkingLot]) -> Garage? {
        lots.flatMap(all).compactMap { garage in outlines[garage.name].map { (garage, ParkingGeometry.distance(c, toArea: $0)) } }
            .filter { $0.1 <= 40 }.min { $0.1 < $1.1 }?.0
    }
}

/// The garage's floors, one above the other. Tap yours.
struct GaragePicture: View {
    let garage: Garage
    let spot: ParkingDetails
    var onPick: ((Garage.Floor, Garage.Block) -> Void)?
    @Environment(\.colorScheme) private var scheme

    static let ground = Color(light: Color(rgb: 0xDDEBCB), dark: Color(rgb: 0x17302F))
    private static let plate: CGFloat = 34

    var body: some View {
        let isNight = scheme == .dark, mine = garage.level(of: spot)
        VStack(spacing: 7) {
            ForEach(garage.floors) { floor in
                HStack(spacing: 4) {
                    if floor.blocks.count > 1 {
                        Text("Level \(floor.level)")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color(rgb: LotMap.Ink.name(isNight)).opacity(mine == nil || mine == floor.level ? 1 : 0.7))
                            .frame(width: 52, alignment: .leading)
                            .accessibilityHidden(true)
                    }
                    HStack(spacing: 3 - Slab.slant) {
                        ForEach(floor.blocks, id: \.section) { block in
                            plate(floor, block, isMine: mine == floor.level && spot.section == block.section, isDim: mine != nil, isNight: isNight)
                        }
                    }
                }
                .zIndex(mine == floor.level ? 1 : 0)
            }
        }
        .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 18)
        .frame(maxWidth: .infinity)
        .background(Self.ground)
        .dynamicTypeSize(...DynamicTypeSize.large)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(garage.name)
        .accessibilityIdentifier("garagePicture")
    }

    private func plate(_ floor: Garage.Floor, _ block: Garage.Block, isMine: Bool, isDim: Bool, isNight: Bool) -> some View {
        let fill = LotMap.Ink.section(block.tint, isNight), isAlone = floor.blocks.count == 1
        return Button { onPick?(floor, block) } label: {
            ZStack(alignment: .top) {
                Slab().fill(Color(rgb: LotMap.Ink.mix(fill, 0x3B2F55, 0.4))).offset(y: 7)
                Slab().fill(Color(rgb: fill))
                Slab().strokeBorder(isMine ? Color(rgb: LotMap.Ink.gold) : .white.opacity(isNight ? 0.25 : 0.75), lineWidth: isMine ? 4 : 1.5)
                HStack(spacing: 6) {
                    Text(block.name.isEmpty ? "Level \(floor.level)" : block.name)
                        .font(.system(size: isAlone ? 19 : 14, weight: .bold, design: .serif).italic())
                    if isAlone, !block.name.isEmpty {
                        Spacer(minLength: 4)
                        Text(isMine ? "Level \(floor.level)" : "Level \(floor.level), \(block.range)")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                            .padding(.trailing, isMine ? 54 : 6)
                    }
                }
                .foregroundStyle(Color(rgb: LotMap.Ink.name(isNight)))
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, isAlone ? Slab.slant + 6 : Slab.slant - 6)
                .frame(maxWidth: .infinity, minHeight: Self.plate, alignment: isAlone ? .leading : .center)
            }
            .frame(height: Self.plate)
            .padding(.bottom, 7)
            .opacity(isDim && !isMine ? 0.72 : 1)
            .contentShape(Slab())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(onPick != nil)
        .accessibilityRemoveTraits(onPick == nil ? .isButton : [])
        .overlay(alignment: isAlone ? .topTrailing : .top) {
            if isMine { CarPin().scaleEffect(0.8, anchor: .bottom).offset(x: isAlone ? -24 : 0, y: isAlone ? -CarPin.height + 24 : -CarPin.height + 8).allowsHitTesting(false) }
        }
        .accessibilityLabel([block.name, "level \(floor.level)", block.range].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(isMine ? .isSelected : [])
        .accessibilityIdentifier("floor-\(floor.level)-\(block.section)")
    }
}

/// A floor seen from a little above
private struct Slab: InsettableShape {
    static let slant: CGFloat = 24
    var inset: CGFloat = 0

    func path(in r: CGRect) -> Path {
        let r = r.insetBy(dx: inset, dy: inset)
        var path = Path()
        path.move(to: CGPoint(x: r.minX + Self.slant, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX - Self.slant, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> Slab { Slab(inset: inset + amount) }
}
