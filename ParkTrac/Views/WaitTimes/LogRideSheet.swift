import PhotosUI
import SwiftData
import SwiftUI

/// "Rode It": logs a ride you've been on, with its wait, a note and a photo.
struct LogRideSheet: View {
    let ride: DisplayRide
    let parkName: String
    let resort: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(WaitTimesViewModel.self) private var viewModel

    @State private var waitMinutes: Int? = nil
    @State private var notes = ""
    @State private var riddenAt = Date()
    @State private var saved = false
    @State private var photoItem: PhotosPickerItem?
    @State private var photoImage: UIImage?
    @State private var saveFailure: SaveFailure?

    private var isNearRopeDrop: Bool {
        guard let park = viewModel.currentParks.first(where: { $0.id == ride.parkId }) else { return false }
        let openTime = viewModel.schedule(for: park, on: riddenAt).first { !$0.isExtraHours && !$0.isTicketedEvent }?.openingDate
        return RopeDropLogging.isNearOpen(riddenAt: riddenAt, openTime: openTime)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Ride") {
                    LabeledContent("Attraction", value: ride.name)
                    LabeledContent("Park", value: parkName)
                    DatePicker("Date & Time", selection: $riddenAt, displayedComponents: [.date, .hourAndMinute])
                }

                Section("Wait Time (optional)") {
                    if let current = ride.waitMinutes, ride.isOperating {
                        HStack {
                            Text("Current wait: \(current) min")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Use this") { waitMinutes = current }
                                .font(.caption)
                        }
                    }

                    Stepper(
                        waitMinutes.map { "\($0) minutes" } ?? "Not recorded",
                        value: Binding(
                            get: { waitMinutes ?? 0 },
                            set: { waitMinutes = $0 == 0 ? nil : $0 }
                        ),
                        in: 0...300,
                        step: 5
                    )
                }

                Section("Notes (optional)") {
                    TextField("e.g. front row, single rider…", text: $notes, axis: .vertical)
                        .lineLimit(3...5)
                }

                Section("Photo (optional)") {
                    if let photoImage {
                        HStack {
                            Image(uiImage: photoImage)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 60, height: 60)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            Spacer()
                            Button("Remove", role: .destructive) {
                                self.photoImage = nil
                                photoItem = nil
                            }
                        }
                    } else {
                        PhotosPicker(selection: $photoItem, matching: .images) {
                            Label("Add a Photo", systemImage: "photo.badge.plus")
                        }
                    }
                }
            }
            .navigationTitle("Log Ride")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { saveLog() }
                        .fontWeight(.semibold)
                }
            }
            .overlay {
                if saved {
                    VStack {
                        Spacer()
                        Label("Ride logged!", systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.white)
                            .padding()
                            .background(.green, in: Capsule())
                            .padding(.bottom, 32)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(.spring(response: 0.4), value: saved)
                }
            }
            .saveFailureAlert($saveFailure)
        }
        .onChange(of: photoItem) { _, newItem in
            Task {
                guard let data = try? await newItem?.loadTransferable(type: Data.self) else { return }
                photoImage = UIImage(data: data)
            }
        }
    }

    private func saveLog() {
        let log = RideLog(
            rideId: ride.id,
            rideName: ride.name,
            parkId: ride.parkId,
            parkName: parkName,
            resort: resort,
            riddenAt: riddenAt,
            waitMinutes: waitMinutes,
            notes: notes,
            photoData: photoImage?.jpegData(compressionQuality: 0.7),
            wasGoodTimeDeal: GoodTimeService.shared.deal(for: ride.id) != nil,
            wasNearRopeDrop: isNearRopeDrop
        )
        do {
            try context.insertAndSave(log)
        } catch {
            saveFailure = SaveFailure("Your ride", error) { saveLog() }
            return
        }
        RideMilestoneService.checkMilestones(rideId: ride.id, rideName: ride.name, resort: resort, context: context)

        withAnimation { saved = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { dismiss() }
    }
}
