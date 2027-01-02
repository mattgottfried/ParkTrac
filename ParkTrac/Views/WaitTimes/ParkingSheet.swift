import SwiftUI
import MapKit
import PhotosUI

/// Save where you parked, then find your way back. Opened from the map's menu, My Day, the car
/// pin, or `thrilltrack://parking`.
struct ParkingSheet: View {
    let resort: ParkGroup

    @Environment(\.dismiss) private var dismiss
    @Environment(WaitTimesViewModel.self) private var viewModel
    @AppStorage(ParkingReminder.enabledKey) private var remindBeforeClose = true
    @State private var parking = ParkingService.shared
    @State private var locationService = LocationService()
    @State private var editor: SpotEditor

    @State private var note = ""
    @State private var isSaving = false
    @State private var locateError: String?
    @State private var showCamera = false
    @State private var showLibrary = false
    @State private var photoItem: PhotosPickerItem?
    @State private var pendingPhoto: UIImage?
    @State private var showClearConfirm = false
    @State private var showFullPhoto = false
    @State private var isChanging = false
    @FocusState private var isWritingNote: Bool

    init(resort: ParkGroup) {
        self.resort = resort
        _editor = State(initialValue: SpotEditor(resort: resort))
    }

    private var spot: ParkingSpot? { parking.spot(for: resort) }
    /// Logged already, from the parking form or with a visit
    private var countsParking: Bool { VisitDraft.hasParking(on: .now, resort: resort, book: SavingsStore.shared.book) }
    private var photo: UIImage? { pendingPhoto ?? parking.photo(for: resort) }

    var body: some View {
        NavigationStack {
            Group {
                if let spot { found(spot) } else { saving }
            }
            .navigationTitle(spot == nil ? "Save Parking Spot" : "My Car")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(spot == nil ? "Cancel" : "Done") { commitNote(); dismiss() }.accessibilityIdentifier("closeParking")
                }
            }
            .navigationDestination(isPresented: $isChanging) { changing }
        }
        .tint(Theme.accentText)
        .onAppear {
            note = spot?.note ?? ""
            locationService.requestAndStart()
        }
        .task { if spot == nil { await editor.locate(mayAsk: true) } }
        .onDisappear { locationService.stop() }
        .onChange(of: isWritingNote) { _, isWriting in if !isWriting { commitNote() } }
        // The other phone can change it while this is open
        .onChange(of: spot) { _, new in
            if let new, new.details != editor.details, !isChanging { editor.load(new.details) }
            if let new, !isWritingNote { note = new.note }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { applyPhoto(image) }
                photoItem = nil
            }
        }
        .photosPicker(isPresented: $showLibrary, selection: $photoItem, matching: .images)
        .fullScreenCover(isPresented: $showCamera) { CameraPicker { applyPhoto($0) }.ignoresSafeArea() }
        .sheet(isPresented: $showFullPhoto) {
            if let photo { Image(uiImage: photo).resizable().scaledToFit().presentationDragIndicator(.visible) }
        }
    }

    // MARK: Not saved yet

    private var saving: some View {
        Form {
            SpotFields(editor: editor)
            if let locateError {
                Section { InlineNotice(text: locateError, kind: .warning) }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            Section {
                TextField("Note, like the nearest tram stop", text: $note, axis: .vertical).lineLimit(1...4).focused($isWritingNote)
                photoMenu { LabeledContent {  Text(pendingPhoto == nil ? "Add" : "Added").foregroundStyle(Theme.accentText) } label: { Text("Photo of the row sign").foregroundStyle(Color(uiColor: .label)) } }
            } footer: {
                Text("The spot syncs to your other devices through iCloud. The photo stays on this phone.")
            }
            HelpMapSection()
        }
        .canvasBackground()
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            BottomActionBar(title: isSaving ? "Finding Your Spot…" : "Save Spot", enabled: !isSaving) { Task { await saveHere() } }
                .accessibilityIdentifier("saveSpot")
        }
    }

    // MARK: Saved

    private static let overlap: CGFloat = 24

    private func found(_ spot: ParkingSpot) -> some View {
        let place = parking.place(of: spot)
        return ScrollView {
            VStack(spacing: 0) {
                picture(spot, place)
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(Self.heading(spot)).displayFont(29, relativeTo: .title).accessibilityAddTraits(.isHeader).accessibilityIdentifier("carPlace")
                        Text(detail(spot, place)).font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)
                    if place != nil {
                        Button {
                            commitNote()
                            ParkingService.openWalkingDirections(to: spot)
                        } label: {
                            Text("Walk There in Maps").font(.headline).foregroundStyle(Theme.onAccent).frame(maxWidth: .infinity, minHeight: 42)
                        }
                        .buttonStyle(.borderedProminent).buttonBorderShape(.roundedRectangle(radius: 14)).tint(Theme.accent)
                    }
                    if let locateError { InlineNotice(text: locateError, kind: .warning) }
                    aboutCard
                    if let draft = PocketVisitDraft.parked(spot) { PocketLogButton(countsParking ? "Log Today's Visit" : "Log Today's Visit and Parking", draft: .visit(draft)) }
                    changeCard(spot)
                }
                .padding(.horizontal, Theme.Space.gutter).padding(.top, 20).padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.canvas, in: UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous))
                .padding(.top, -Self.overlap)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.canvas.ignoresSafeArea())
        .confirmationDialog("Clear parking spot?", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("Clear Spot", role: .destructive) { clear() }
        } message: {
            Text("Removes it from your other devices too.")
        }
    }

    @ViewBuilder
    private func picture(_ spot: ParkingSpot, _ place: CLLocationCoordinate2D?) -> some View {
        let lot = spot.lot.flatMap(ParkingLots.lot(named:))
        if let map = spot.lot.flatMap(LotMap.named) {
            LotPicture(map: map, spot: spot.details, fix: spot.coordinate, me: locationService.userCoordinate, covered: Self.overlap).frame(height: 402)
        } else if let garage = lot.flatMap({ Garage.all(in: $0).first { $0.level(of: spot.details) != nil } }) {
            GaragePicture(garage: garage, spot: spot.details).padding(.bottom, Self.overlap).background(GaragePicture.ground)
        } else if let place {
            Map(initialPosition: .region(MKCoordinateRegion(center: place, latitudinalMeters: 400, longitudinalMeters: 400))) {
                Annotation(spot.title, coordinate: place, anchor: .bottom) { CarPin() }
                UserAnnotation()
            }
            .frame(height: 320)
            .accessibilityLabel("Map showing your car")
        } else {
            Color.clear.frame(height: Self.overlap)
        }
    }

    /// "Moana, row 310", "Shrek 3, 310", "Orange Garage, level 4"
    static func heading(_ spot: ParkingSpot) -> String {
        let d = spot.details.normalized
        let words = d.isEmpty || spot.details.locationText.isEmpty ? [] : [d.section, d.level.map { "level \($0)" }, d.row.map { row in
            let label = d.lot.flatMap(ParkingLots.lot(named:))?.rowLabel ?? "Row"
            return label.isEmpty ? row : "\(label.lowercased()) \(row)"
        }].compactMap { $0 }
        let text = words.joined(separator: ", ")
        return text.isEmpty ? spot.trimmedNote.isEmpty ? "Your car" : spot.trimmedNote : text.prefix(1).uppercased() + text.dropFirst()
    }

    /// "EPCOT lot, 0.2 mi, about 5 min walk. Saved 9:12 AM."
    private func detail(_ spot: ParkingSpot, _ place: CLLocationCoordinate2D?) -> String {
        var parts: [String] = []
        if let lot = spot.lot { parts.append(LotMap.named(lot) == nil ? lot : "\(lot) lot") }
        if let place, let me = locationService.userCoordinate {
            let meters = ParkingDistance.meters(from: me, to: place)
            parts.append(meters < 20 ? "right where you are" : ParkingDistance.describe(meters: meters).replacingOccurrences(of: " · ", with: ", "))
        }
        let saved = "Saved \(spot.savedAt.formatted(date: .omitted, time: .shortened))"
        return parts.isEmpty ? saved : "\(parts.joined(separator: ", "))\n\(saved)"
    }

    private var aboutCard: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Note")
                TextField("Add one", text: $note, axis: .vertical).multilineTextAlignment(.trailing).lineLimit(1...4).focused($isWritingNote)
            }
            .row()
            Divider().padding(.leading, 16)
            HStack {
                Text("Row sign photo")
                Spacer()
                if photo != nil {
                    Button("View") { showFullPhoto = true }.frame(minHeight: 44).contentShape(Rectangle())
                    photoMenu { Image(systemName: "ellipsis.circle").frame(minWidth: 36, minHeight: 44).contentShape(Rectangle()) }.accessibilityLabel("Change photo")
                } else {
                    photoMenu { Text("Add").frame(minHeight: 44).contentShape(Rectangle()) }
                }
            }
            .row()
            Divider().padding(.leading, 16)
            Toggle(isOn: $remindBeforeClose) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remind me before closing")
                    Text("30 minutes before the last park closes").font(.caption).foregroundStyle(.secondary)
                }
            }
            .tint(Theme.accent)
            .onChange(of: remindBeforeClose) { _, _ in refreshReminder() }
            .row()
        }
        .cardStyle(padding: 0)
    }

    private func changeCard(_ spot: ParkingSpot) -> some View {
        VStack(spacing: 0) {
            Button { isChanging = true } label: {
                HStack {
                    Text("Change Section or Row").foregroundStyle(Color.primary)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .row().contentShape(Rectangle())
            }
            .accessibilityIdentifier("changeSpot")
            Divider().padding(.leading, 16)
            Button { Task { await moveHere() } } label: {
                HStack {
                    Text(isSaving ? "Finding Your Spot…" : "Move Spot to Here").foregroundStyle(Theme.accentText)
                    Spacer()
                }
                .row().contentShape(Rectangle())
            }
            .disabled(isSaving)
            Divider().padding(.leading, 16)
            Button(role: .destructive) { showClearConfirm = true } label: {
                HStack { Text("Clear Spot").foregroundStyle(Theme.loss); Spacer() }.row().contentShape(Rectangle())
            }
            .accessibilityIdentifier("clearSpot")
        }
        .buttonStyle(.plain)
        .cardStyle(padding: 0)
    }

    private var changing: some View {
        Form {
            SpotFields(editor: editor, savedNote: "Tap the right section or row. It's saved as you change it.")
            HelpMapSection()
        }
        .canvasBackground()
        .navigationTitle("Change Spot")
        .onChange(of: editor.details) { _, _ in commitDetails() }
    }

    private func photoMenu(@ViewBuilder label: () -> some View) -> some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) { Button { showCamera = true } label: { Label("Take Photo", systemImage: "camera") } }
            Button { showLibrary = true } label: { Label("Choose from Library", systemImage: "photo") }
            if photo != nil {
                Button(role: .destructive) {
                    pendingPhoto = nil
                    if spot != nil { parking.setPhoto(nil, resort: resort) }
                } label: { Label("Remove Photo", systemImage: "trash") }
            }
        } label: { label() }
    }

    // MARK: Actions

    /// Saves it where you're standing, or what you've picked when GPS can't help
    @MainActor
    private func saveHere() async {
        isWritingNote = false
        locateError = nil
        isSaving = true
        defer { isSaving = false }
        var failure: String?
        if !(editor.fix.map { Date.now.timeIntervalSince($0.timestamp) < 120 && $0.horizontalAccuracy <= 25 } ?? false) {
            do { editor.apply(try await PreciseLocator().locate(), isInsideAPark: editor.fix != nil && !editor.usesLocation) }
            catch PreciseLocator.Failure.denied { failure = "Location is off for ThrillTrack." }
            catch { failure = "GPS couldn't find you." }
        }
        let hasNote = !note.trimmingCharacters(in: .whitespaces).isEmpty
        guard editor.hasPick || hasNote || pendingPhoto != nil || editor.coordinate(isAtCar: true) != nil else {
            locateError = "\(failure ?? "GPS wasn't exact enough.") Tap your section on the map, or pick it in the menus, and save again."
            return
        }
        editor.save(note: note, isAtCar: true)
        if let pendingPhoto {
            parking.setPhoto(pendingPhoto, resort: resort)
            self.pendingPhoto = nil
        }
        refreshReminder()
    }

    /// The car's new place, with the section and row that go with it
    @MainActor
    private func moveHere() async {
        locateError = nil
        isSaving = true
        defer { isSaving = false }
        do {
            let location = try await PreciseLocator().locate()
            parking.updateLocation(location.coordinate, resort: resort)
            let moved = SpotEditor(resort: resort)
            moved.apply(location, isInsideAPark: false)
            if moved.source != nil, moved.details != editor.details {
                editor.load(moved.details)
                commitDetails()
            }
            refreshReminder()
        } catch PreciseLocator.Failure.denied {
            locateError = "Location is off for ThrillTrack. Change the section and row instead, or turn location on in Settings."
        } catch {
            locateError = "GPS couldn't find you. Try again in the open, or change the section and row."
        }
    }

    private func clear() {
        parking.clear(resort: resort)
        ParkingReminder.cancel(resort: resort)
        note = ""
        pendingPhoto = nil
        locateError = nil
        editor = SpotEditor(resort: resort)
    }

    private func commitNote() {
        guard spot != nil, note != spot?.note else { return }
        parking.updateNote(note, resort: resort)
        refreshReminder()   // the reminder quotes the note
    }

    private func commitDetails() {
        guard let spot, editor.details != spot.details.normalized else { return }
        parking.updateDetails(editor.details, resort: resort)
        refreshReminder()   // the reminder quotes the spot
    }

    private func refreshReminder() {
        ParkingReminder.update(resort: resort, schedule: viewModel.todaySchedule(forResort: resort))
    }

    private func applyPhoto(_ image: UIImage) {
        if spot == nil {
            pendingPhoto = image   // saved with the spot
        } else {
            parking.setPhoto(image, resort: resort)
        }
    }
}

private extension View {
    /// A line in one of My Car's cards
    func row() -> some View { padding(.horizontal, 16).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 52) }
}

/// "Help Map This Lot": off unless you turn it on, after it says what it sends
private struct HelpMapSection: View {
    @AppStorage(ParkingSharing.consentKey) private var consent = 0
    @State private var asks = false

    var body: some View {
        Section {
            Toggle("Help Map This Lot", isOn: Binding(
                get: { consent == ParkingSharing.consentVersion },
                // Turning it on asks first; turning it off just does it
                set: { on in if on { asks = true } else { ParkingSharing.setOn(false) } }))
                .alert(ParkingSharing.question, isPresented: $asks) {
                    Button("Share") { ParkingSharing.setOn(true) }
                    Button("Not Now", role: .cancel) {}
                } message: {
                    Text(ParkingSharing.explanation)
                }
        } footer: {
            Text("Off unless you turn it on. It shares the GPS location and row of spots you save, without your name, so everyone's guesses get better.")
        }
    }
}

// MARK: - Camera

/// UIImagePickerController wrapper — PhotosPicker can't open the camera.
private struct CameraPicker: UIViewControllerRepresentable {
    var onPick: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onPick(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}
