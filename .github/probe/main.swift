// Temporary: shows how SwiftData behaves in the two cases the tests found. Delete it with the fix.
// On a Mac: cd ParkTrac/Models && xcrun swiftc -swift-version 5 -o /tmp/probe ../../.github/probe/main.swift PlanItem.swift WaitTimeRecord.swift DowntimeRecord.swift && /tmp/probe
import Foundation
import SwiftData

func say(_ name: String, _ work: () throws -> Any) {
    do { print("PROBE \(name): \(try work())") } catch {
        let e = error as NSError
        print("PROBE \(name): THREW \(error) [\(e.domain) \(e.code)]")
    }
}
func run(_ c: String, _ args: String...) -> Int32 {
    let p = Process(); p.executableURL = URL(filePath: c); p.arguments = args
    try? p.run(); p.waitUntilExit(); return p.terminationStatus
}

// MARK: 1. The cleanup's queries

let day = 86_400.0, now = Date(timeIntervalSince1970: 1_800_025_200)
let cutoff = now.addingTimeInterval(-90 * day), orphanCutoff = now.addingTimeInterval(-day)
let schema = Schema([PlanItem.self, WaitTimeRecord.self, DowntimeRecord.self])
let memory = try ModelContainer(for: schema, configurations: [ModelConfiguration("m", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)])
do {
    let c = ModelContext(memory)
    for d in [91.0, 89] { c.insert(WaitTimeRecord(rideId: "r", rideName: "R", parkId: "p", recordedAt: now.addingTimeInterval(-d * day), waitMinutes: 10, status: "OPERATING")) }
    for (d, h) in [(95.0, 1.0 as Double?), (50, 1), (2, nil), (0.5, nil)] {
        let r = DowntimeRecord(rideId: "r", rideName: "R", parkId: "p", downStart: now.addingTimeInterval(-d * day))
        r.downEnd = h.map { r.downStart.addingTimeInterval($0 * 3600) }
        c.insert(r)
    }
    try c.save()
}
say("waits older than 90 days (want 1)") { try ModelContext(memory).fetch(FetchDescriptor<WaitTimeRecord>(predicate: #Predicate { $0.recordedAt < cutoff })).count }
say("ended, force unwrap as now (want 1)") { try ModelContext(memory).fetch(FetchDescriptor<DowntimeRecord>(predicate: #Predicate { r in r.downEnd != nil && r.downEnd! < cutoff })).count }
say("open over a day (want 1)") { try ModelContext(memory).fetch(FetchDescriptor<DowntimeRecord>(predicate: #Predicate { r in r.downEnd == nil && r.downStart < orphanCutoff })).count }
say("ended, if let (want 1)") { try ModelContext(memory).fetch(FetchDescriptor<DowntimeRecord>(predicate: #Predicate { r in if let end = r.downEnd { end < cutoff } else { false } })).count }
say("started before the cutoff, then filtered (want 1)") { try ModelContext(memory).fetch(FetchDescriptor<DowntimeRecord>(predicate: #Predicate { $0.downStart < cutoff })).filter { $0.downEnd.map { $0 < cutoff } ?? false }.count }

// MARK: 2. A save the store refuses

func state(_ c: ModelContext) -> String {
    let all = FetchDescriptor<PlanItem>()
    var saved = FetchDescriptor<PlanItem>(); saved.includePendingChanges = false
    func n(_ f: () throws -> Int) -> String { (try? f()).map(String.init) ?? "threw" }
    return "fetch \(n { try c.fetch(all).count }) fetchCount \(n { try c.fetchCount(all) }) fetch-saved \(n { try c.fetch(saved).count }) count-saved \(n { try c.fetchCount(saved) })"
        + " inserted \(c.insertedModelsArray.count) deleted \(c.deletedModelsArray.count) changes \(c.hasChanges)"
}
let planOnly = Schema([PlanItem.self])
let tmp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
do {
    let url = tmp.appending(path: "readonly.store")
    _ = try ModelContainer(for: planOnly, configurations: [ModelConfiguration(schema: planOnly, url: url, cloudKitDatabase: .none)])
    let container = try ModelContainer(for: planOnly, configurations: [ModelConfiguration(schema: planOnly, url: url, allowsSave: false, cloudKitDatabase: .none)])
    let c = ModelContext(container); c.autosaveEnabled = false
    print("PROBE read-only, at first: \(state(c))")
    let item = PlanItem(title: "New")
    c.insert(item)
    print("PROBE read-only, inserted: \(state(c))")
    say("read-only save") { try c.save(); return "saved" }
    print("PROBE read-only, after the failed save: \(state(c))")
    c.delete(item)
    print("PROBE read-only, then deleted: \(state(c)) context nil \(item.modelContext == nil)")
    c.processPendingChanges()
    print("PROBE read-only, then processed: \(state(c))")
    say("read-only second save") { try c.save(); return "saved" }
    print("PROBE read-only, after a second save: \(state(c))")
    print("PROBE read-only, another context: \(state(ModelContext(container)))")
}

do {
    let url = tmp.appending(path: "readonly2.store")
    _ = try ModelContainer(for: planOnly, configurations: [ModelConfiguration(schema: planOnly, url: url, cloudKitDatabase: .none)])
    let container = try ModelContainer(for: planOnly, configurations: [ModelConfiguration(schema: planOnly, url: url, allowsSave: false, cloudKitDatabase: .none)])
    let c = ModelContext(container); c.autosaveEnabled = false
    let item = PlanItem(title: "New")
    c.insert(item)
    say("read-only save, rollback") { try c.save(); return "saved" }
    c.rollback()
    print("PROBE read-only, rolled back: \(state(c)) context nil \(item.modelContext == nil) title \(item.title)")
}

/// The fix being considered: save what's waiting, then add, and roll back if that's refused
func add(_ item: PlanItem, to c: ModelContext) throws {
    if c.hasChanges { try c.save() }
    c.insert(item)
    do { try c.save() } catch { c.rollback(); throw error }
}

// MARK: 3. A full disk, then room again and another try

/// What a form does: add, save, and on failure clean up. Then room is made and it's tried again.
@MainActor func fullDisk(_ name: String, pending: Bool = true, viaAdd: Bool = false, cleanUp: (ModelContext, PlanItem) -> Void) {
    let id = UUID().uuidString.prefix(8)
    let image = tmp.appending(path: "\(id).dmg").path, mount = "/Volumes/probe\(id)"
    guard run("/usr/bin/hdiutil", "create", "-quiet", "-size", "6m", "-fs", "HFS+", "-volname", "probe\(id)", image) == 0,
          run("/usr/bin/hdiutil", "attach", "-quiet", image) == 0 else { print("PROBE \(name): no disk image"); return }
    defer { _ = run("/usr/bin/hdiutil", "detach", "-quiet", "-force", mount) }
    do {
        let url = URL(filePath: mount).appending(path: "app.store")
        let container = try ModelContainer(for: planOnly, configurations: [ModelConfiguration(schema: planOnly, url: url, cloudKitDatabase: .none)])
        let c = ModelContext(container); c.autosaveEnabled = false
        let existing = PlanItem(title: "Existing")
        c.insert(existing); try c.save()
        // Waiting changes the guest hasn't saved
        if pending {
            existing.isDone = true
            c.insert(PlanItem(title: "Waiting"))
        }

        let filler = URL(filePath: mount).appending(path: "filler")
        FileManager.default.createFile(atPath: filler.path, contents: nil)
        let handle = try FileHandle(forWritingTo: filler)
        for size in [65_536, 4_096, 512] { while (try? handle.write(contentsOf: Data(count: size))) != nil {} }
        try? handle.synchronize()

        let big = String(repeating: "x", count: 400_000)
        let item = PlanItem(title: "New", notes: big)
        if viaAdd {
            say("\(name) full add") { try add(item, to: c); return "saved (disk wasn't full)" }
        } else {
            c.insert(item)
            say("\(name) full save") { try c.save(); return "saved (disk wasn't full)" }
            cleanUp(c, item)
        }
        print("PROBE \(name), cleaned up: \(state(c))")
        try? handle.close()
        try FileManager.default.removeItem(at: filler)
        if viaAdd {
            say("\(name) retry") { try add(PlanItem(title: "New", notes: big), to: c); return "saved" }
        } else {
            c.insert(PlanItem(title: "New", notes: big))
            say("\(name) retry") { try c.save(); return "saved" }
        }
        print("PROBE \(name), after the retry: \(state(c))")
        let titles = try ModelContext(container).fetch(FetchDescriptor<PlanItem>()).map { "\($0.title)\($0.isDone ? "+done" : "")" }.sorted()
        print("PROBE \(name), in the store (want Existing+done, New, Waiting): \(titles)")
    } catch { print("PROBE \(name): THREW \(error)") }
}
fullDisk("disk, delete as now") { c, item in c.delete(item) }
fullDisk("disk, delete and process") { c, item in c.delete(item); c.processPendingChanges() }
fullDisk("disk, left in") { _, _ in }
fullDisk("disk, rollback") { c, _ in c.rollback() }
fullDisk("disk, nothing waiting, delete as now", pending: false) { c, item in c.delete(item) }
fullDisk("disk, the fix, nothing waiting", pending: false, viaAdd: true) { _, _ in }
fullDisk("disk, the fix, changes waiting", viaAdd: true) { _, _ in }
