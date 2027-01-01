import CoreTransferable
import Foundation
import SwiftData
import UniformTypeIdentifiers

/// A spreadsheet that's written when it's shared. Writing it whenever Activity opened took longer
/// than the list did, with a few years of purchases.
struct RecordExport: Transferable {
    enum Kind { case visits, purchases }
    let kind: Kind
    let container: ModelContainer

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { Data(try await $0.file().text.utf8) }
            .suggestedFileName { $0.kind == .visits ? "ThrillTrack Visits.csv" : "ThrillTrack Spending.csv" }
    }

    @MainActor
    func file() throws -> CSVFile {
        let context = container.mainContext
        switch kind {
        case .visits:    return DataExport.visits(try context.fetch(FetchDescriptor<VisitSaving>()), name: SavingsStore.shared.name)
        case .purchases: return DataExport.purchases(try context.fetch(FetchDescriptor<PurchaseLog>()))
        }
    }
}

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
