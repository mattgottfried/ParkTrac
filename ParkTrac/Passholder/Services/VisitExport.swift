import Foundation

extension DataExport {
    /// Every logged visit, with what admission and parking were valued at
    static func visits(_ visits: [VisitSaving], name: (String) -> String) -> CSVFile {
        let rows = visits.sorted { $0.date < $1.date }.map { v -> [String] in
            func money(_ value: Double) -> String { String(format: "%.2f", value) }
            let hasParking = v.parkingValue > 0
            return [CSV.timestamp.string(from: v.date), v.resort, v.parkName, v.holders.map(name).joined(separator: "; "), money(v.gateValue),
                    AdmissionMethod(rawValue: v.admissionMethod)?.exportName ?? "", v.parkingType, money(v.parkingValue),
                    hasParking ? v.parkingHolders.map(name).joined(separator: "; ") : "", money(v.totalValue), v.typedNote]
        }
        return CSVFile(fileName: "ThrillTrack Visits.csv",
                       text: CSV.make(header: ["Date", "Resort", "Park", "Passes Used", "Admission per Person", "Valued At", "Parking Type",
                                               "Parking per Car", "Parking Pass", "Total Value", "Note"], rows: rows))
    }
}

private extension AdmissionMethod {
    var exportName: String {
        switch self {
        case .legacy:    return ""
        case .published: return "Single-day ticket"
        case .multiDay:  return "Multi-day ticket"
        case .custom:    return "Custom"
        case .excluded:  return "Not counted"
        case .unknown:   return "Unknown"
        }
    }
}
