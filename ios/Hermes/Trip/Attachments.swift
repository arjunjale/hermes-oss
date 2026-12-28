import SwiftUI
import PhotosUI
import QuickLook
import UniformTypeIdentifiers
import HermesCore
import HermesSync

/// Files on a plan: tickets, confirmations, photos. Stored on the server by their sha256
/// (or, for a trip on this phone, on the phone); opened with Quick Look. Viewers without
/// download rights still see them inline.
struct AttachmentsSection: View {
    let store: TripStore
    let item: Item

    @State private var photos: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var uploading = 0
    @State private var preview: URL?
    @State private var error: String?

    private var atts: [Attachment] { item.attachments ?? [] }
    private var canAdd: Bool { store.can.edit && store.mode != .demo }

    var body: some View {
        Section {
            if !atts.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(atts) { a in
                            // Held, it has a menu of its own: in a list, `contextMenu` goes with the row,
                            // and every file would get the first one's.
                            if store.can.edit {
                                Menu {
                                    Button(role: .destructive) { store.dispatch(.detach(id: item.id, attachmentId: a.id)) } label: {
                                        Label("Remove from plan", systemImage: "minus.circle")
                                    }
                                } label: {
                                    AttachmentTile(store: store, attachment: a)
                                } primaryAction: {
                                    Task { await open(a) }
                                }
                                .buttonStyle(.plain)
                            } else {
                                Button { Task { await open(a) } } label: { AttachmentTile(store: store, attachment: a) }.buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
                // On a row, like the pickers below: a modifier on the section goes on every row,
                // and several previews of one file close each other.
                .quickLookPreview($preview)
            }
            if uploading > 0 {
                HStack { ProgressView(); Text("Uploading \(uploading)…").foregroundStyle(.secondary) }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            if canAdd {
                PhotosPicker(selection: $photos, maxSelectionCount: 10, matching: .any(of: [.images, .screenshots])) {
                    Label("Add photos", systemImage: "photo.on.rectangle")
                }
                .onChange(of: photos) {
                    let picked = photos, had = atts.count
                    photos = []
                    Task {
                        for (n, p) in picked.enumerated() {
                            guard let data = try? await p.loadTransferable(type: Data.self) else { continue }
                            let type = p.supportedContentTypes.first ?? .jpeg
                            let ext = type.preferredFilenameExtension ?? "jpg"
                            await upload(data, name: "Photo \(had + n + 1).\(ext)", mime: type.preferredMIMEType ?? "image/jpeg")
                        }
                    }
                }
                Button { importing = true } label: { Label("Add files", systemImage: "doc.badge.plus") }
                    .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                        guard case .success(let urls) = result else { return }
                        Task {
                            for url in urls {
                                let ok = url.startAccessingSecurityScopedResource()
                                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                                guard let data = try? Data(contentsOf: url) else { continue }
                                let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
                                await upload(data, name: url.lastPathComponent, mime: mime)
                            }
                        }
                    }
            } else if atts.isEmpty {
                Text(store.mode == .demo ? "Files need a Hermes server." : "No files.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Files")
        }
    }

    private func upload(_ data: Data, name: String, mime: String) async {
        if store.mode == .local {
            do {
                let size = mime.hasPrefix("image/") ? UIImage(data: data)?.size : nil
                let a = try store.addLocalFile(data, name: name, mime: mime, width: size.map { Int($0.width) }, height: size.map { Int($0.height) })
                store.dispatch(.attach(id: item.id, attachments: [a]))
                error = nil
            } catch {
                self.error = error.localizedDescription
            }
            return
        }
        uploading += 1
        defer { uploading -= 1 }
        do {
            let a = try await store.upload(data, name: name, mime: mime)
            store.dispatch(.attach(id: item.id, attachments: [a]))
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func open(_ a: Attachment) async {
        do {
            let url = try await store.file(a)
            preview = url
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct AttachmentTile: View {
    let store: TripStore
    let attachment: Attachment
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.fill.tertiary)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: icon).font(.title2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 84, height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(attachment.name)
                .font(.caption2)
                .lineLimit(1)
                .frame(width: 84)
        }
        .task(id: attachment.id) {
            guard attachment.mime.hasPrefix("image/"),
                  let url = try? await store.file(attachment),
                  let img = UIImage(contentsOfFile: url.path) else { return }
            image = await img.byPreparingThumbnail(ofSize: CGSize(width: 200, height: 200))
        }
    }

    private var icon: String {
        if attachment.mime == "application/pdf" { return "doc.richtext" }
        if attachment.mime.hasPrefix("image/") { return "photo" }
        return "doc"
    }
}
