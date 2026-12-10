import SwiftUI
import AVKit

struct GalleryView: View {
    @ObservedObject private var store = GalleryStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var selected: GalleryItem?

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 2)]

    var body: some View {
        NavigationView {
            Group {
                if store.items.isEmpty {
                    Text("No photos or videos yet")
                        .foregroundColor(.secondary)
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(store.items) { item in
                                Thumb(item: item)
                                    .onTapGesture { selected = item }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Private Gallery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .fullScreenCover(item: $selected) { item in
                ItemDetailView(item: item)
            }
        }
        .themed()
        .onAppear { store.reload() }
    }
}

struct Thumb: View {
    let item: GalleryItem
    @State private var image: UIImage?

    var body: some View {
        Color.gray.opacity(0.2)
            .aspectRatio(1, contentMode: .fit)
            .overlay(
                GeometryReader { geo in
                    if let image = image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                    }
                }
            )
            .overlay(
                Group {
                    if item.isVideo {
                        Image(systemName: "play.circle.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                            .shadow(radius: 2)
                    }
                }
            )
            .clipped()
            .onAppear {
                if image == nil {
                    Thumbnailer.make(for: item) { image = $0 }
                }
            }
    }
}

struct ItemDetailView: View {
    let item: GalleryItem
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var message: String?
    @State private var image: UIImage?
    @State private var player = AVPlayer()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if item.isVideo {
                VideoPlayer(player: player)
            } else if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            }

            VStack {
                HStack(spacing: 24) {
                    Button("Close") { dismiss() }
                    Spacer()
                    Button {
                        GalleryStore.shared.exportToPhotos(item) { ok in
                            message = ok ? "Copied to Photos" : "Could not copy"
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    Button { confirmDelete = true } label: {
                        Image(systemName: "trash")
                    }
                }
                .font(.title3)
                .foregroundColor(.white)
                .padding()
                .background(Color.black.opacity(0.5))

                if let m = message {
                    Text(m)
                        .font(.footnote)
                        .foregroundColor(.white)
                        .padding(8)
                        .background(Capsule().fill(Color.black.opacity(0.7)))
                }
                Spacer()
            }
        }
        .confirmationDialog("Delete this item?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                player.pause()
                GalleryStore.shared.delete(item)
                dismiss()
            }
        }
        .onAppear {
            if item.isVideo {
                player.replaceCurrentItem(with: AVPlayerItem(url: item.url))
            } else {
                image = UIImage(contentsOfFile: item.url.path)
            }
        }
        .onDisappear { player.pause() }
    }
}
