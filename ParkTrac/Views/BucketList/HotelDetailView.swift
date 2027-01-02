import SwiftUI
import SwiftData
import PhotosUI

struct HotelDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    let hotel: HotelStay

    @State private var isVisited: Bool
    @State private var checkIn: Date
    @State private var checkOut: Date
    @State private var roomType: String
    @State private var mattRating: Int
    @State private var heatherRating: Int
    @State private var notes: String
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var photoImages: [UIImage] = []
    @State private var photosChanged = false
    @State private var saveFailure: SaveFailure?

    init(hotel: HotelStay) {
        self.hotel = hotel
        _isVisited = State(initialValue: hotel.isVisited)
        _checkIn = State(initialValue: hotel.checkIn ?? .now)
        _checkOut = State(initialValue: hotel.checkOut ?? Calendar.current.date(byAdding: .day, value: 1, to: .now)!)
        _roomType = State(initialValue: hotel.roomType)
        _mattRating = State(initialValue: hotel.mattRating)
        _heatherRating = State(initialValue: hotel.wifeRating)
        _notes = State(initialValue: hotel.notes)
        _photoImages = State(initialValue: hotel.photoData.compactMap { UIImage(data: $0) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(hotel.hotelName).font(.headline)
                        HStack {
                            Text(hotel.resort).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(hotel.tier)
                                .font(.caption.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(tierColor.opacity(0.15))
                                .foregroundStyle(tierColor)
                                .clipShape(Capsule())
                        }
                    }
                }

                if let resort = HotelMatch.resort(hotel.resort) {
                    HotelAvailabilitySection(hotelName: hotel.hotelName, resort: resort)
                }
                if let resort = ParkGroup(rawValue: hotel.resort) {
                    PocketLogButton("Log Hotel Spending", draft: .purchase(.at(hotel, resort: resort)))
                }

                Section("Stay") {
                    Toggle("Stayed Here", isOn: $isVisited)
                    if isVisited {
                        DatePicker("Check-In", selection: $checkIn, displayedComponents: .date)
                        DatePicker("Check-Out", selection: $checkOut, in: checkIn..., displayedComponents: .date)
                        TextField("Room Type", text: $roomType)
                    }
                }

                if isVisited {
                    Section("Ratings") {
                        StarRatingView(label: appState.raterOneLabel, rating: $mattRating)
                        StarRatingView(label: appState.raterTwoLabel, rating: $heatherRating)
                    }

                    Section("Notes") {
                        TextEditor(text: $notes)
                            .frame(minHeight: 80)
                    }

                    Section("Photos") {
                        if !photoImages.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(photoImages.indices, id: \.self) { i in
                                        Image(uiImage: photoImages[i])
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 100, height: 100)
                                            .clipShape(RoundedRectangle(cornerRadius: 8))
                                    }
                                }
                            }
                        }
                        PhotosPicker(selection: $selectedPhotos, matching: .images) {
                            Label("Add Photos", systemImage: "photo.badge.plus")
                        }
                    }
                }
            }
            .navigationTitle("Hotel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                }
            }
            .onChange(of: selectedPhotos) { _, newItems in
                Task { await loadPhotos(from: newItems) }
            }
            .saveFailureAlert($saveFailure)
        }
    }

    private var tierColor: Color {
        switch hotel.tier {
        case "Deluxe", "Premier":    return .purple
        case "Disney Vacation Club": return .blue
        case "Preferred":            return .green
        case "Moderate", "Standard": return .orange
        default:                     return .gray
        }
    }

    private func loadPhotos(from items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        // Append so newly picked photos join the already-saved ones
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                photoImages.append(image)
                photosChanged = true
            }
        }
        selectedPhotos = []
    }

    private func save() async {
        hotel.isVisited = isVisited
        hotel.checkIn = isVisited ? checkIn : nil
        hotel.checkOut = isVisited ? checkOut : nil
        hotel.roomType = roomType
        hotel.mattRating = isVisited ? mattRating : 0
        hotel.wifeRating = isVisited ? heatherRating : 0
        hotel.notes = notes
        // Re-encode only when photos changed — repeated JPEG passes degrade quality
        if photosChanged {
            hotel.photoData = photoImages.compactMap { $0.jpegData(compressionQuality: 0.7) }
        }
        do {
            try RecordSaving.save(context)
            dismiss()
        } catch {
            saveFailure = SaveFailure("Your changes", error) { Task { await save() } }
        }
    }
}

/// Seven nights of availability and the lowest rate for two adults, from a chosen first night
/// (up to ~4 months out) — Parky's daily check of Disney's / Universal's booking sites.
struct HotelAvailabilitySection: View {
    let hotelName: String
    let resort: String
    @State private var from = Date.now
    @State private var nights: [HotelNight] = []
    @State private var loaded = false

    var body: some View {
        Section {
            DatePicker("First Night", selection: $from,
                       in: Date.now...Date.now.addingTimeInterval(118 * 86_400), displayedComponents: .date)
            if nights.isEmpty {
                Text(loaded ? "No availability data for this hotel." : "Checking…")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(nights) { n in
                LabeledContent(label(n.night)) {
                    Text(n.summary)
                        .font(.caption)
                        .foregroundStyle(n.available ? Color.primary : Color.red)
                }
            }
            Link(ParkyCredit.text, destination: ParkyCredit.url).font(.caption2)
        } header: {
            Text("Availability")
        } footer: {
            Text("Lowest rate for two adults as the booking site showed it on Parky's last daily check — book on Disney's or Universal's site.")
        }
        .task(id: EpicDay.key(from)) {
            loaded = false
            nights = HotelMatch.nights(for: hotelName, in: await ParkyClient.shared.hotels(resort: resort, date: EpicDay.key(from)))
            loaded = true
        }
    }

    private func label(_ night: String) -> String {
        guard let d = EpicDay.date(night) else { return night }
        var style = Date.FormatStyle().weekday(.abbreviated).month(.abbreviated).day()
        style.timeZone = EpicDay.timeZone
        return d.formatted(style)
    }
}
