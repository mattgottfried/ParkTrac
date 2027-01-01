import Foundation
import OSLog
import SwiftData
import SwiftUI

// One way to save, and one way to say it didn't work. See docs/reliability-integration.md.
//
// - A form: `try context.insertAndSave(record)`, dismiss only after it returns, and on an error set a
//   `SaveFailure` shown with `.saveFailureAlert($failure)`. The form keeps what was typed.
// - A change made outside a form (a checkbox, a swipe): `context.saveOrReport("…")`. A banner at the
//   top of the app offers Try Again.
// - Housekeeping nobody asked for: `context.saveOrLog("…")`.

extension Logger {
    /// Saves and the data store. Never log what a record says, only what kind it is.
    static let storage = Logger(subsystem: Bundle.main.bundleIdentifier ?? "ParkTrac", category: "storage")
}

enum RecordSaving {
    /// Tests make saves fail with `RecordSaving.$simulatedFailure.withValue(error) { … }`
    @TaskLocal static var simulatedFailure: (any Error)?

    static func save(_ context: ModelContext) throws {
        if let simulatedFailure { throw simulatedFailure }
        try clearRefusedRecords(context)
        try context.save()
    }

    /// When a store refuses a save partway (a full disk), it keeps the new records and writes them
    /// with the next save that works, whatever was done to them here since: deleted, rolled back, or
    /// being saved again. Trying again would add a second one. Reading makes it let go of them, so
    /// read from each store this save will write to.
    fileprivate static func clearRefusedRecords(_ context: ModelContext) throws {
        var read = Set<ObjectIdentifier>()
        for record in context.insertedModelsArray + context.changedModelsArray + context.deletedModelsArray
        where read.insert(ObjectIdentifier(type(of: record))).inserted {
            try count(record, in: context)
        }
    }

    fileprivate static func count<T: PersistentModel>(_ record: T, in context: ModelContext) throws {
        var one = FetchDescriptor<T>()
        one.fetchLimit = 1
        _ = try context.fetchCount(one)
    }

    /// For the log and storage details. Domain and code only: an error's text can name files or records.
    static func describe(_ error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)" + error.underlyingErrors.map { " < " + describe($0) }.joined()
    }
}

extension ModelContext {
    /// Adds these records and saves. If that fails they're taken back out, so trying again can't add
    /// them twice, and anything else that was waiting to be saved is still there.
    ///
    /// What's waiting is saved first, on its own, because taking the new records out is a
    /// `rollback()`, which undoes every other unsaved change too.
    ///
    /// - Parameter change: changes to other records that belong in the same save. They're undone
    ///   with it, so don't make them before calling this.
    func insertAndSave(_ records: [any PersistentModel], with change: () -> Void = {}) throws {
        if hasChanges { try RecordSaving.save(self) }
        for record in records { insert(record) }
        change()
        do {
            try RecordSaving.save(self)
        } catch {
            rollback()
            // The store lets go of them now, in case the next save is an automatic one
            for record in records { try? RecordSaving.count(record, in: self) }
            throw error
        }
    }

    func insertAndSave(_ record: any PersistentModel, with change: () -> Void = {}) throws {
        try insertAndSave([record], with: change)
    }

    /// Saves changes already made to records. If that fails they stay waiting, and the app's
    /// "not saved" banner offers to try again. `what` starts its title: "Your plan".
    @MainActor @discardableResult
    func saveOrReport(_ what: String) -> Bool {
        do {
            try RecordSaving.save(self)
            SaveFailureCenter.shared.changesSaved()
            return true
        } catch {
            SaveFailureCenter.shared.report(
                SaveFailure(what, error, hint: "The change is waiting to be saved.") { [self] in saveOrReport(what) },
                isWaitingToSave: true)
            return false
        }
    }

    /// For work the guest didn't ask for, where there's nothing for them to do about it. Tried
    /// again with the next save. `what` is only for the log.
    @discardableResult
    func saveOrLog(_ what: String) -> Bool {
        do {
            try RecordSaving.save(self)
            return true
        } catch {
            Logger.storage.error("Couldn't save \(what, privacy: .private): \(RecordSaving.describe(error), privacy: .public)")
            return false
        }
    }
}

// MARK: - Telling the guest

/// A save that didn't work, in words for the guest.
struct SaveFailure: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let retry: (@MainActor () -> Void)?

    /// - Parameters:
    ///   - what: starts the title, e.g. "Your reservation" → "Your reservation wasn't saved"
    ///   - hint: where the data is now. The default suits a form that stays open.
    init(_ what: String, _ error: any Error, hint: String = "What you entered is still here.",
         retry: (@MainActor () -> Void)? = nil) {
        title = "\(what) wasn't saved"
        let advice: String
        if Self.isStorageFull(error) {
            advice = "Your device is out of storage. Free up some space in the Settings app, then try again."
        } else if retry == nil {
            advice = "Something went wrong while saving."
        } else {
            advice = "Something went wrong while saving. Try again in a moment."
        }
        message = "\(advice) \(hint)"
        self.retry = retry
        Logger.storage.error("\(what, privacy: .private) wasn't saved: \(RecordSaving.describe(error), privacy: .public)")
    }

    /// Looks through the errors inside this one too: the full disk is usually a few levels down.
    static func isStorageFull(_ error: any Error) -> Bool {
        let error = error as NSError
        switch (error.domain, error.code) {
        case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError), (NSPOSIXErrorDomain, Int(ENOSPC)), ("NSSQLiteErrorDomain", 13):
            return true
        default:
            let inside = error.underlyingErrors + (error.userInfo["NSDetailedErrors"] as? [any Error] ?? [])
            return (error.userInfo["NSSQLiteErrorDomain"] as? Int) == 13 || inside.contains(where: isStorageFull)
        }
    }
}

/// Failed saves with no open form to show them: My Day's checkboxes, lists, the app's own actions.
/// `UnsavedChangesBanner` shows the latest one at the top of the app until it's dealt with.
@MainActor
@Observable
final class SaveFailureCenter {
    static let shared = SaveFailureCenter()

    private(set) var current: SaveFailure?
    /// The change is still in the data context, so any later save that works includes it
    @ObservationIgnored private var isWaitingToSave = false

    func report(_ failure: SaveFailure, isWaitingToSave: Bool = false) {
        current = failure
        self.isWaitingToSave = isWaitingToSave
    }

    func retry() {
        let failure = current
        current = nil
        failure?.retry?()   // reports again if it still doesn't work
    }

    func dismiss() { current = nil }

    func changesSaved() {
        if isWaitingToSave { current = nil }
    }
}

extension View {
    /// An alert for a form whose save didn't work, with Try Again.
    func saveFailureAlert(_ failure: Binding<SaveFailure?>) -> some View {
        alert(failure.wrappedValue?.title ?? "",
              isPresented: Binding(get: { failure.wrappedValue != nil },
                                   set: { if !$0 { failure.wrappedValue = nil } }),
              presenting: failure.wrappedValue) { shown in
            if let retry = shown.retry {
                Button("Try Again") {
                    Task {
                        // Let this alert close first, or a second failure couldn't show its own
                        try? await Task.sleep(for: .milliseconds(500))
                        retry()
                    }
                }
            }
            Button(shown.retry == nil ? "OK" : "Not Now", role: .cancel) {}
        } message: { shown in
            Text(shown.message)
        }
    }
}

/// "Your plan wasn't saved · Try Again", for failures outside a form.
struct UnsavedChangesBanner: View {
    private var center: SaveFailureCenter { .shared }

    var body: some View {
        if let failure = center.current {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.footnote.weight(.semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text(failure.title).font(.caption.weight(.semibold))
                    Text(failure.message).font(.caption2)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if failure.retry != nil {
                    Button("Try Again") { center.retry() }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .tint(.white)
                }
                Button { center.dismiss() } label: { Image(systemName: "xmark") }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.red)
            .accessibilityElement(children: .contain)
        }
    }
}
