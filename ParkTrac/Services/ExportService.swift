import Foundation
import CoreTransferable
import UniformTypeIdentifiers

// MARK: - CSV

enum CSV {
    /// RFC 4180 quoting: wrap in quotes when the field has a comma, quote or newline;
    /// double any quotes inside.
    static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else {
            return field
        }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func make(header: [String], rows: [[String]]) -> String {
        ([header] + rows)
            .map { $0.map(escape).joined(separator: ",") }
            .joined(separator: "\n") + "\n"
    }

    /// Locale-independent timestamp so spreadsheets parse it the same everywhere.
    static let timestamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()
}

/// A CSV the share sheet can save to Files, AirDrop, or open in Numbers.
struct CSVFile: Transferable {
    let fileName: String
    let text: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.text.utf8) }
            .suggestedFileName { $0.fileName }
    }
}

enum DataExport {
    static func rideLog(_ logs: [RideLog]) -> CSVFile {
        let rows = logs.sorted { $0.riddenAt < $1.riddenAt }.map { log in
            [CSV.timestamp.string(from: log.riddenAt), log.resort, log.parkName, log.rideName,
             log.waitMinutes.map(String.init) ?? "", log.actualWaitMinutes.map(String.init) ?? "",
             log.notes, log.officialName]
        }
        return CSVFile(
            fileName: "ThrillTrack Rides.csv",
            text: CSV.make(header: ["Date", "Resort", "Park", "Ride", "Posted Wait (min)",
                                    "Actual Wait (min)", "Notes", "Official Ride Name"], rows: rows))
    }

    static func purchases(_ purchases: [PurchaseLog]) -> CSVFile {
        // New columns go at the end, so a spreadsheet built on an older export still lines up
        let rows = purchases.sorted { $0.date < $1.date }.map { p -> [String] in
            func money(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "" }
            let discount = ["confirmed": "Confirmed", "suggested": "Estimated", "none": "None"][p.discountBasis] ?? ""
            return [CSV.timestamp.string(from: p.date), p.resort, p.category, money(p.amount), p.note,
                    p.park, money(p.listAmount), money(p.discountAmount), discount, money(p.taxAmount), money(p.tipAmount),
                    money(p.ineligibleAmount), p.passHolder.replacingOccurrences(of: "guest:", with: ""), p.memo]
        }
        return CSVFile(
            fileName: "ThrillTrack Spending.csv",
            text: CSV.make(header: ["Date", "Resort", "Category", "Amount", "Note", "Park", "Before Discount", "Discount",
                                    "Discount Status", "Tax", "Tip", "Not Eligible", "Pass Used", "Your Note"], rows: rows))
    }

    /// Ratings, visited status, notes and any CLOSED flag — everything but the photos
    /// themselves, which don't fit in a CSV. `raterOneLabel`/`raterTwoLabel` name the two rating
    /// columns (`AppState.raterOneLabel`/`raterTwoLabel` — default "Matt" / "Heather").
    static func bucketRestaurants(_ restaurants: [BucketRestaurant], raterOneLabel: String, raterTwoLabel: String) -> CSVFile {
        let rows = restaurants.sorted { $0.name < $1.name }.map { r in
            [r.name, r.park, r.resort, r.category, r.isVisited ? "Yes" : "No",
             r.visitDate.map { CSV.timestamp.string(from: $0) } ?? "",
             r.mattRating > 0 ? String(format: "%.1f", r.mattRating) : "",
             r.wifeRating > 0 ? String(format: "%.1f", r.wifeRating) : "",
             r.isClosed ? "Yes" : "No", r.notes]
        }
        return CSVFile(
            fileName: "ThrillTrack Bucket List - Restaurants.csv",
            text: CSV.make(header: ["Name", "Park", "Resort", "Category", "Visited", "Visit Date",
                                    raterOneLabel, raterTwoLabel, "Closed", "Notes"], rows: rows))
    }

    static func hotelStays(_ hotels: [HotelStay], raterOneLabel: String, raterTwoLabel: String) -> CSVFile {
        let rows = hotels.sorted { $0.hotelName < $1.hotelName }.map { h in
            [h.hotelName, h.resort, h.tier, h.isVisited ? "Yes" : "No",
             h.checkIn.map { CSV.timestamp.string(from: $0) } ?? "",
             h.checkOut.map { CSV.timestamp.string(from: $0) } ?? "", h.roomType,
             h.mattRating > 0 ? String(h.mattRating) : "", h.wifeRating > 0 ? String(h.wifeRating) : "", h.notes]
        }
        return CSVFile(
            fileName: "ThrillTrack Bucket List - Hotels.csv",
            text: CSV.make(header: ["Hotel", "Resort", "Tier", "Visited", "Check-In", "Check-Out",
                                    "Room Type", raterOneLabel, raterTwoLabel, "Notes"], rows: rows))
    }

    static func characterMeets(_ characters: [CharacterMeet]) -> CSVFile {
        let rows = characters.sorted { $0.character < $1.character }.map { c in
            [c.character, c.park, c.resort, c.location, c.isMet ? "Yes" : "No",
             c.metDate.map { CSV.timestamp.string(from: $0) } ?? "", c.notes]
        }
        return CSVFile(
            fileName: "ThrillTrack Bucket List - Characters.csv",
            text: CSV.make(header: ["Character", "Park", "Resort", "Location", "Met", "Date", "Notes"], rows: rows))
    }
}

// MARK: - Day summary

/// Plain-text recap of a park day for Messages / Notes.
enum DaySummary {
    struct Ride {
        let name: String
        let postedWait: Int?
        let actualWait: Int?
    }

    static func text(date: Date, resort: String, rides: [Ride],
                     planDone: Int, planTotal: Int, spent: Double,
                     currencyCode: String = "USD", people: [String] = []) -> String {
        var lines = ["🎢 ThrillTrack · \(date.formatted(date: .abbreviated, time: .omitted)) · \(resort)"]
        if !people.isEmpty {
            lines.append("With \(NameList.format(people, maxShown: 6))")
        }

        if rides.isEmpty {
            lines.append("No rides logged yet.")
        } else {
            lines.append("")
            lines.append("Rides (\(rides.count)):")
            for ride in rides {
                switch (ride.postedWait, ride.actualWait) {
                case let (posted?, actual?):
                    lines.append("• \(ride.name) — posted \(posted) min, waited \(actual)")
                case let (posted?, nil):
                    lines.append("• \(ride.name) — posted \(posted) min")
                case let (nil, actual?):
                    lines.append("• \(ride.name) — waited \(actual) min")
                case (nil, nil):
                    lines.append("• \(ride.name)")
                }
            }
            let saved = rides.compactMap { r -> Int? in
                guard let p = r.postedWait, let a = r.actualWait else { return nil }
                return p - a
            }
            if !saved.isEmpty {
                let total = saved.reduce(0, +)
                lines.append(total >= 0
                    ? "Beat the posted waits by \(total) min total."
                    : "Waited \(-total) min longer than posted in total.")
            }
        }

        if planTotal > 0 {
            lines.append("")
            lines.append("Plan: \(planDone) of \(planTotal) done")
        }
        if spent > 0 {
            lines.append("Spent: \(spent.formatted(.currency(code: currencyCode)))")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Name lists

/// "Matt", "Matt & Heather", "Matt, Heather & Jake", "Matt, Heather, Jake & 2 more"
enum NameList {
    static func format(_ names: [String], maxShown: Int = 3) -> String {
        let clean = names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !clean.isEmpty else { return "" }
        if clean.count > maxShown {
            let shown = clean.prefix(maxShown).joined(separator: ", ")
            return "\(shown) & \(clean.count - maxShown) more"
        }
        if clean.count == 1 { return clean[0] }
        return clean.dropLast().joined(separator: ", ") + " & " + clean.last!
    }
}
