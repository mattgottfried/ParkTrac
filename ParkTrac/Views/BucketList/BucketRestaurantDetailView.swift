import SwiftUI
import SwiftData
import PhotosUI

struct BucketRestaurantDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    let restaurant: BucketRestaurant

    @State private var isVisited: Bool
    @State private var visitDate: Date
    @State private var mattRating: Int
    @State private var heatherRating: Int
    @State private var notes: String
    @State private var selectedPhotos: [PhotosPickerItem] = []
    @State private var photoImages: [UIImage]
    @State private var photosChanged = false
    @State private var saveFailure: SaveFailure?

    init(restaurant: BucketRestaurant) {
        self.restaurant = restaurant
        _isVisited = State(initialValue: restaurant.isVisited)
        _visitDate = State(initialValue: restaurant.visitDate ?? .now)
        _mattRating = State(initialValue: Int(restaurant.mattRating.rounded()))
        _heatherRating = State(initialValue: Int(restaurant.wifeRating.rounded()))
        _notes = State(initialValue: restaurant.notes)
        _photoImages = State(initialValue: restaurant.photoData.compactMap { UIImage(data: $0) })
    }

    var body: some View {
        NavigationStack {
            Form {
                if restaurant.isClosed {
                    Section {
                        Label("This restaurant has permanently closed. Your rating and notes are kept, but it can't be visited anymore.", systemImage: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
                if !restaurant.countsTowardList {
                    Section {
                        Label("Carts, stands and Starbucks don't count toward your Bucket List. Anything you've saved here is kept.", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(restaurant.name).font(.headline)
                            Text(restaurant.park).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(restaurant.category)
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(categoryColor.opacity(0.15))
                            .foregroundStyle(categoryColor)
                            .clipShape(Capsule())
                    }
                }

                Section("Visit") {
                    Toggle("Visited", isOn: $isVisited)
                    if isVisited {
                        DatePicker("Date", selection: $visitDate, displayedComponents: .date)
                    }
                    if !restaurant.isClosed, let resort = ParkGroup(rawValue: restaurant.resort) {
                        PocketLogButton("Log a Purchase Here", draft: .purchase(.at(restaurant, resort: resort)))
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
            .navigationTitle("Restaurant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                }
            }
            .onChange(of: selectedPhotos) { _, newItems in
                Task { await loadPhotos(from: newItems) }
            }
            .saveFailureAlert($saveFailure)
        }
    }

    private func loadPhotos(from items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self),
               let image = UIImage(data: data) {
                photoImages.append(image)
                photosChanged = true
            }
        }
        selectedPhotos = []
    }

    private var categoryColor: Color {
        switch restaurant.category {
        case "Signature Dining": return .purple
        case "Character Dining": return .blue
        case "Table Service":    return .green
        case "Dinner Show":      return .orange
        default:                 return .gray
        }
    }

    private func save() {
        restaurant.isVisited = isVisited
        restaurant.visitDate = isVisited ? visitDate : nil
        if isVisited {
            // The stars edit whole numbers but the model stores halves (e.g. 4.5
            // from seed data) — only overwrite a rating the user actually changed
            if mattRating != Int(restaurant.mattRating.rounded()) {
                restaurant.mattRating = Double(mattRating)
            }
            if heatherRating != Int(restaurant.wifeRating.rounded()) {
                restaurant.wifeRating = Double(heatherRating)
            }
        } else {
            restaurant.mattRating = 0
            restaurant.wifeRating = 0
        }
        restaurant.notes = notes
        if photosChanged {
            restaurant.photoData = photoImages.compactMap { $0.jpegData(compressionQuality: 0.7) }
        }
        do {
            try RecordSaving.save(context)
            dismiss()
        } catch {
            saveFailure = SaveFailure("Your changes", error) { save() }
        }
    }
}
