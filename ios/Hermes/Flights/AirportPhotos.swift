import SwiftUI
import ImageIO
import PhotosUI
import QuickLook
import HermesCore
import HermesSync

/// Pictures side by side, to flick through. Tap one to see it whole; hold it for more.
struct PictureStrip: View {
    let pictures: [AirportPicture]
    /// The airport new ones go with; nil where there's no adding.
    var adding: String?
    /// Says which airport each is of.
    var named = false

    @Environment(AppModel.self) private var model
    @State private var shown: URL?
    @State private var choosing = false
    @State private var camera = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var coming = 0
    @State private var problem: String?
    @State private var deleting: AirportPicture.ID?

    private let height: CGFloat = 132

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if pictures.isEmpty && coming == 0 {
                if adding != nil { empty }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(pictures) { tile($0) }
                        ForEach(0..<coming, id: \.self) { _ in
                            ProgressView().frame(width: 100, height: height).background(.fill.quaternary, in: shape)
                        }
                        if adding != nil {
                            menu { Image(systemName: "plus").font(.title3.weight(.semibold)).foregroundStyle(.tint).frame(width: 64, height: height).background(.fill.quaternary, in: shape) }
                                .accessibilityLabel("Add pictures")
                        }
                    }
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .animation(.snappy, value: pictures)
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.red).padding(.horizontal, 16) }
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 10, trailing: 0))
        .listRowSeparator(.hidden)
        .quickLookPreview($shown, in: pictures.map { model.pictures.file($0) })
        .photosPicker(isPresented: $choosing, selection: $picked, maxSelectionCount: 20, matching: .images)
        .onChange(of: picked) {
            guard !picked.isEmpty else { return }
            let these = picked
            picked = []
            Task { await add(these) }
        }
        .fullScreenCover(isPresented: $camera) {
            CameraView { data in
                camera = false
                if let data { Task { await add(data, taken: Fmt.localDayString(Date())) } }
            }
            .ignoresSafeArea()
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }

    private var empty: some View {
        menu {
            HStack(spacing: 12) {
                Image(systemName: "photo.badge.plus").font(.title3).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Add pictures").font(.subheadline.weight(.semibold))
                    Text("The view from the gate, the lounge, the plane").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .contentShape(Rectangle())
            .background(.fill.quaternary, in: shape)
        }
        .padding(.horizontal, 16)
    }

    /// Straight to Photos, unless there's a camera to choose instead.
    @ViewBuilder private func menu(@ViewBuilder label: () -> some View) -> some View {
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Menu {
                Button { choosing = true } label: { Label("Choose from Photos", systemImage: "photo.on.rectangle") }
                Button { camera = true } label: { Label("Take a picture", systemImage: "camera") }
            } label: { label() }
                .buttonStyle(.plain)
        } else {
            Button { choosing = true } label: { label() }.buttonStyle(.plain)
        }
    }

    private func tile(_ p: AirportPicture) -> some View {
        let shape = shape
        let width = height * min(1.6, max(0.75, CGFloat(p.width) / CGFloat(max(1, p.height))))
        // A menu of its own: in a list, `contextMenu` goes with the row, and every picture would get the first one's.
        return Menu {
            ShareLink(item: model.pictures.file(p))
            if adding != nil, pictures.first?.id != p.id {
                Button { withAnimation { model.pictures.putFirst(p.id) } } label: { Label("Put first", systemImage: "arrow.left.to.line") }
            }
            Button(role: .destructive) { deleting = p.id } label: { Label("Delete", systemImage: "trash") }
        } label: {
            PictureView(file: model.pictures.file(p), side: 480)
                .frame(width: width, height: height)
                .overlay(alignment: .bottomLeading) {
                    let text = [named ? p.airport : nil, p.taken.map(Fmt.shortDateYear)].compactMap { $0 }.joined(separator: " · ")
                    if !text.isEmpty {
                        Text(text)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 9)
                            .padding(.top, 18)
                            .padding(.bottom, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom))
                    }
                }
                .clipShape(shape)
                .contentShape(shape)
        } primaryAction: {
            shown = model.pictures.file(p)
        }
        .buttonStyle(.plain)
        .confirmationDialog("Delete this picture?", isPresented: Binding(get: { deleting == p.id }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { withAnimation { model.pictures.remove(p.id) } }
        } message: { Text("It's taken out of Hermes. If it's in Photos too, that one stays.") }
        .accessibilityLabel("Picture of \(p.airport)\(p.taken.map { ", \(Fmt.shortDateYear($0))" } ?? "")")
    }

    private func add(_ items: [PhotosPickerItem]) async {
        guard let adding else { return }
        problem = nil
        coming = items.count
        var lost = 0
        for i in items {
            do {
                guard let data = try await i.loadTransferable(type: Data.self) else { throw AirportPictures.Unreadable() }
                try await model.pictures.add(data, to: adding)
            } catch { lost += 1 }
            coming -= 1
        }
        if lost > 0 { problem = lost == 1 ? "One picture couldn't be added." : "\(lost) pictures couldn't be added." }
    }

    private func add(_ data: Data, taken: String) async {
        guard let adding else { return }
        problem = nil
        coming = 1
        do { try await model.pictures.add(data, to: adding, taken: taken) } catch { problem = error.localizedDescription }
        coming = 0
    }
}

/// A picture from a file, read no bigger than it's shown and kept while there's room.
struct PictureView: View {
    let file: URL
    /// The longest side, in pixels.
    let side: Int
    @State private var image: UIImage?

    private static let kept = NSCache<NSString, UIImage>()

    var body: some View {
        let ready = image ?? Self.kept.object(forKey: key)
        Color.clear
            .overlay { if let ready { Image(uiImage: ready).resizable().scaledToFill() } }
            .background(.fill.quaternary)
            .clipped()
            .task(id: file) {
                if let k = Self.kept.object(forKey: key) { image = k; return }
                image = nil
                let (file, side) = (file, side)
                let made = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                    guard let s = CGImageSourceCreateWithURL(file as CFURL, nil),
                          let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary) else { return nil }
                    return UIImage(cgImage: i)
                }.value
                guard let made, !Task.isCancelled else { return }
                Self.kept.setObject(made, forKey: key)
                image = made
            }
    }

    private var key: NSString { "\(side) \(file.path)" as NSString }
}

/// The phone's camera, for one picture.
private struct CameraView: UIViewControllerRepresentable {
    /// Nil if you changed your mind.
    let done: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.delegate = context.coordinator
        return c
    }

    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Data?) -> Void
        init(done: @escaping (Data?) -> Void) { self.done = done }
        func imagePickerController(_ c: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            done((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95))
        }
        func imagePickerControllerDidCancel(_ c: UIImagePickerController) { done(nil) }
    }
}
