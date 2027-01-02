import SwiftUI
import SwiftData
import PhotosUI

/// Park, person, date and note: the same collapsed block at the bottom of every money form.
struct LogDetailsSection<Extra: View>: View {
    let resort: ParkGroup
    @Binding var park: String
    @Binding var holder: String
    @Binding var date: Date
    @Binding var memo: String
    @ViewBuilder var extra: Extra
    private let store = SavingsStore.shared

    var body: some View {
        Picker("Park", selection: $park) {
            Text("None").tag("")
            // A place can be outside the parks (CityWalk, Disney Springs)
            if !park.isEmpty, !PassPark.parks(at: resort).contains(where: { $0.name == park }) { Text(park).tag(park) }
            ForEach(PassPark.parks(at: resort)) { Text($0.name).tag($0.name) }
        }
        let people = store.people(at: resort)
        if people.count > 1 || !people.contains(where: { $0.key == holder }) {
            Picker("Whose pass", selection: $holder) {
                if !people.contains(where: { $0.key == holder }) { Text(store.name(for: holder)).tag(holder) }
                ForEach(people) { Text($0.name).tag($0.key) }
            }
        }
        DatePicker("Date", selection: $date, in: ...Date.now)
        TextField("Note", text: $memo, axis: .vertical).lineLimit(1...4)
        extra
    }
}

extension LogDetailsSection where Extra == EmptyView {
    init(resort: ParkGroup, park: Binding<String>, holder: Binding<String>, date: Binding<Date>, memo: Binding<String>) {
        self.init(resort: resort, park: park, holder: holder, date: date, memo: memo) { EmptyView() }
    }
}

/// A photo of the receipt, taken or picked. Shrunk before it's saved, since it syncs through iCloud.
struct ReceiptField: View {
    @Binding var data: Data?
    /// Called with a newly added photo
    var onAdd: (UIImage) -> Void = { _ in }

    @State private var item: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showFull = false
    @State private var failed = false

    var body: some View {
        if let data, let image = UIImage(data: data) {
            HStack(spacing: 12) {
                Button { showFull = true } label: {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 48, height: 60)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .accessibilityLabel("View Receipt")
                Text("Receipt attached")
                Spacer()
                Button("Remove", role: .destructive) { self.data = nil; item = nil }
            }
            .buttonStyle(.borderless)
            .fullScreenCover(isPresented: $showFull) { ReceiptViewer(image: image) }
        } else {
            PhotosPicker(selection: $item, matching: .images) { Label("Add Receipt Photo", systemImage: "doc.viewfinder") }
                .onChange(of: item) { _, item in load(item) }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                Button { showCamera = true } label: { Label("Photograph Receipt", systemImage: "camera") }
                    .fullScreenCover(isPresented: $showCamera) { ReceiptCamera { add($0) }.ignoresSafeArea() }
            }
            if failed { InlineNotice(text: "That photo couldn't be opened. Try another one.", kind: .error) }
        }
    }

    private func load(_ item: PhotosPickerItem?) {
        guard let item else { return }
        failed = false
        Task { @MainActor in
            guard let raw = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: raw) else {
                failed = true
                return
            }
            add(image)
        }
    }

    private func add(_ image: UIImage) {
        data = Self.shrunk(image)
        onAdd(image)
    }

    /// Long side at most 1,600 px: still readable, usually under 400 KB
    static func shrunk(_ image: UIImage) -> Data? {
        let long = max(image.size.width, image.size.height) * image.scale
        guard long > 0 else { return nil }
        let ratio = min(1, 1_600 / long)
        let size = CGSize(width: image.size.width * image.scale * ratio, height: image.size.height * image.scale * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format)
            .jpegData(withCompressionQuality: 0.7) { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}

private struct ReceiptViewer: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView([.vertical, .horizontal]) {
                Image(uiImage: image).resizable().scaledToFit().containerRelativeFrame(.horizontal)
                    .accessibilityLabel("Receipt photo")
            }
            .navigationTitle("Receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct ReceiptCamera: UIViewControllerRepresentable {
    let onPick: (UIImage) -> Void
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
        private let parent: ReceiptCamera
        init(_ parent: ReceiptCamera) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onPick(image) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
