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

    private enum Sign { case now, other, unsure }

    /// What the wait sign said
    @State private var sign: Sign
    @State private var otherWait: Int
    @State private var notes = ""
    @State private var riddenAt: Date
    /// What `riddenAt` started as: the wait now only fits a ride taken now
    @State private var openedAt: Date
    @State private var saved = false
    @State private var photoItem: PhotosPickerItem?
    @State private var photoImage: UIImage?
    @State private var saveFailure: SaveFailure?

    init(ride: DisplayRide, parkName: String, resort: String) {
        self.ride = ride
        self.parkName = parkName
        self.resort = resort
        let now = Date(), posted = ride.isOperating ? ride.waitMinutes : nil
        _sign = State(initialValue: posted == nil ? .unsure : .now)
        _otherWait = State(initialValue: min(300, ((posted ?? 30) + 4) / 5 * 5))
        _riddenAt = State(initialValue: now)
        _openedAt = State(initialValue: now)
    }

    /// The posted wait, while the ride is running and the time is still now
    private var waitNow: Int? {
        ride.isOperating && abs(riddenAt.timeIntervalSince(openedAt)) < 60 ? ride.waitMinutes : nil
    }

    /// The choice that stands: the wait now can go away while this is open
    private var chosenSign: Sign { sign == .now && waitNow == nil ? .unsure : sign }

    private var waitMinutes: Int? {
        switch chosenSign {
        case .now:    return waitNow
        case .other:  return otherWait == 0 ? nil : otherWait
        case .unsure: return nil
        }
    }

    private var whenText: String? {
        guard Calendar.current.isDateInToday(riddenAt) else { return nil }
        return "Today, \(riddenAt.formatted(date: .omitted, time: .shortened))"
    }

    private var isNearRopeDrop: Bool {
        guard let park = viewModel.currentParks.first(where: { $0.id == ride.parkId }) else { return false }
        let openTime = viewModel.schedule(for: park, on: riddenAt).first { !$0.isExtraHours && !$0.isTicketedEvent }?.openingDate
        return RopeDropLogging.isNearOpen(riddenAt: riddenAt, openTime: openTime)
    }

    var body: some View {
        RideSheetPage(title: "Rode It", subtitle: ride.name) {
            RideSheetRow(title: "When") {
                DatePick(label: "When", date: $riddenAt, parts: [.date, .hourAndMinute], text: whenText)
            }
            .rideSheetCard()
            waitChoice
            memories
        } footer: {
            Button("Save Ride") { saveLog() }
                .buttonStyle(.wideGold)
                .disabled(saved)
                .accessibilityIdentifier("saveRide")
        }
        .overlay(alignment: .bottom) {
            if saved {
                Label("Ride logged!", systemImage: "checkmark.circle.fill")
                    .type(17, .semibold)
                    .foregroundStyle(Theme.gain)
                    .padding(.horizontal, 20)
                    .frame(minHeight: 50)
                    .background(Theme.card.shadow(.drop(color: .black.opacity(0.15), radius: 8, y: 2)), in: Capsule())
                    .padding(.bottom, 76)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .saveFailureAlert($saveFailure)
        .onChange(of: riddenAt) {
            if sign == .now, waitNow == nil { sign = .unsure }
        }
        .onChange(of: photoItem) { _, newItem in
            Task {
                guard let data = try? await newItem?.loadTransferable(type: Data.self) else { return }
                photoImage = UIImage(data: data)
            }
        }
    }

    private var waitChoice: some View {
        let chosen = chosenSign
        return VStack(alignment: .leading, spacing: 10) {
            PageSection("What did the wait sign say?")
            WrappingRow(spacing: 8) {
                if let waitNow { ChoiceChip(title: "\(waitNow) min now", isSelected: chosen == .now) { sign = .now } }
                ChoiceChip(title: "Another Wait", isSelected: chosen == .other) { sign = .other }
                ChoiceChip(title: "Not Sure", isSelected: chosen == .unsure) { sign = .unsure }
            }
            if chosen == .other {
                RideSheetRow(title: "Wait") {
                    RoundStepper(label: "Wait on the sign", value: $otherWait, range: 0...300, step: 5) { $0 == 0 ? "Not Sure" : "\($0) min" }
                }
                .rideSheetCard()
            }
        }
    }

    private var memories: some View {
        VStack(alignment: .leading, spacing: 10) {
            PageSection("Anything to remember?")
            HStack(alignment: .top, spacing: 10) {
                TextField("Note, like front row", text: $notes, axis: .vertical)
                    .type(17)
                    .lineLimit(1...5)
                    .padding(16)
                    .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
                    .background(Theme.card, in: Self.box)
                    .overlay(Self.box.strokeBorder(Theme.hairline))
                PhotosPicker(selection: $photoItem, matching: .images) { photoTile }
                    .buttonStyle(.plain)
                    .accessibilityLabel(photoImage == nil ? "Add a Photo" : "Change the Photo")
            }
            if photoImage != nil {
                Button("Remove Photo") {
                    photoImage = nil
                    photoItem = nil
                }
                .type(15, .semibold)
                .buttonStyle(TextButtonStyle())
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private static let box = RoundedRectangle(cornerRadius: 16, style: .continuous)

    @ViewBuilder private var photoTile: some View {
        if let photoImage {
            Image(uiImage: photoImage).resizable().scaledToFill().frame(width: 88, height: 88).clipShape(Self.box).contentShape(Self.box)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "camera").font(.system(size: 22))
                Text("Photo").type(14, .semibold).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, 6)
            .frame(width: 88, height: 88)
            .background(Theme.card, in: Self.box)
            .overlay(Self.box.strokeBorder(Theme.hairline))
            .contentShape(Self.box)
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

        withAnimation(.spring(response: 0.4)) { saved = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { dismiss() }
    }
}
