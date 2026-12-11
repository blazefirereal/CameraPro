import SwiftUI
import AVKit

/// Entry point: shows the PIN screen first if a PIN is set and the lock is on.
struct GalleryView: View {
    @ObservedObject private var vault = VaultManager.shared
    @AppStorage(Key.galleryLock) private var galleryLock = true
    @State private var unlocked = false

    var body: some View {
        Group {
            if galleryLock && vault.hasPIN && !unlocked {
                LockView { unlocked = true }
            } else {
                GalleryContent()
            }
        }
        .themed()
    }
}

enum GalleryFilter: String, CaseIterable, Identifiable {
    case all, photos, videos
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .photos: return "Photos"
        case .videos: return "Videos"
        }
    }
    func matches(_ item: GalleryItem) -> Bool {
        switch self {
        case .all: return true
        case .photos: return !item.isVideo
        case .videos: return item.isVideo
        }
    }
}

struct DayGroup: Identifiable {
    let id: Date
    let items: [GalleryItem]
}

struct GalleryContent: View {
    @ObservedObject private var store = GalleryStore.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Key.groupByDate) private var groupByDate = true

    enum GallerySheet: String, Identifiable {
        case backup, share
        var id: String { rawValue }
    }

    @State private var filter: GalleryFilter = .all
    @State private var opened: GalleryItem?
    @State private var selecting = false
    @State private var picked = Set<String>()
    @State private var sheet: GallerySheet?
    @State private var shareURLs: [URL] = []
    @State private var confirmDelete = false
    @State private var info: String?

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 2)]

    private var visibleItems: [GalleryItem] {
        store.items.filter { filter.matches($0) }
    }

    private var pickedItems: [GalleryItem] {
        store.items.filter { picked.contains($0.id) }
    }

    private var groups: [DayGroup] {
        let items = visibleItems
        guard groupByDate else { return [DayGroup(id: Date.distantFuture, items: items)] }
        let cal = Calendar.current
        let dict = Dictionary(grouping: items) { cal.startOfDay(for: $0.date) }
        return dict.keys.sorted(by: >).map { DayGroup(id: $0, items: dict[$0] ?? []) }
    }

    private func heading(for day: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f.string(from: day)
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Picker("Show", selection: $filter) {
                    ForEach(GalleryFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                if visibleItems.isEmpty {
                    Text("Nothing here yet")
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(groups) { group in
                                if groupByDate {
                                    Text(heading(for: group.id))
                                        .font(.subheadline.bold())
                                        .padding(.horizontal, 8)
                                }
                                LazyVGrid(columns: columns, spacing: 2) {
                                    ForEach(group.items) { item in
                                        cell(item)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(selecting ? "\(picked.count) selected" : "Private Gallery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !selecting {
                        Button { sheet = .backup } label: { Image(systemName: "lock.shield") }
                    } else {
                        Button(allVisiblePicked ? "None" : "All") {
                            if allVisiblePicked {
                                picked.removeAll()
                            } else {
                                picked = Set(visibleItems.map { $0.id })
                            }
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 16) {
                        if !store.items.isEmpty {
                            Button(selecting ? "Cancel" : "Select") {
                                selecting.toggle()
                                picked.removeAll()
                            }
                        }
                        if !selecting {
                            Button("Done") { dismiss() }
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if selecting { selectionBar }
            }
            .overlay(alignment: .top) {
                if let m = info {
                    Text(m)
                        .font(.footnote.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(Color.black.opacity(0.75)))
                        .padding(.top, 8)
                }
            }
            .sheet(item: $sheet) { s in
                switch s {
                case .backup:
                    BackupView()
                case .share:
                    ShareSheet(items: shareURLs)
                }
            }
        }
        .fullScreenCover(item: $opened) { item in
            ItemPagerView(filter: filter, start: item)
        }
        .confirmationDialog("Delete \(picked.count) item(s)?", isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(pickedItems)
                picked.removeAll()
                selecting = false
            }
        }
        .onAppear { store.reload() }
    }

    private var allVisiblePicked: Bool {
        !visibleItems.isEmpty && visibleItems.allSatisfy { picked.contains($0.id) }
    }

    private func cell(_ item: GalleryItem) -> some View {
        Thumb(item: item)
            .overlay(alignment: .topTrailing) {
                if selecting {
                    Image(systemName: picked.contains(item.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundColor(.white)
                        .shadow(radius: 2)
                        .padding(6)
                }
            }
            .onTapGesture { tapped(item) }
    }

    private var selectionBar: some View {
        HStack {
            Button {
                shareURLs = pickedItems.map { $0.url }
                sheet = .share
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            Spacer()
            Button {
                let list = pickedItems
                store.exportToPhotos(list) { ok in
                    show(ok ? "Copied \(list.count) to Photos" : "Could not copy to Photos")
                }
            } label: {
                Label("To Photos", systemImage: "square.and.arrow.down")
            }
            Spacer()
            Button(role: .destructive) { confirmDelete = true } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .disabled(picked.isEmpty)
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
    }

    private func tapped(_ item: GalleryItem) {
        if selecting {
            if picked.contains(item.id) { picked.remove(item.id) } else { picked.insert(item.id) }
        } else {
            opened = item
        }
    }

    private func show(_ text: String) {
        info = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if info == text { info = nil }
        }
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

/// Full-screen viewer. Swipe left and right to move between items.
struct ItemPagerView: View {
    let filter: GalleryFilter
    @ObservedObject private var store = GalleryStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var current: String
    @State private var confirmDelete = false
    @State private var message: String?

    init(filter: GalleryFilter, start: GalleryItem) {
        self.filter = filter
        _current = State(initialValue: start.id)
    }

    private var items: [GalleryItem] {
        store.items.filter { filter.matches($0) }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $current) {
                ForEach(items) { item in
                    MediaPage(item: item).tag(item.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            VStack {
                HStack(spacing: 24) {
                    Button("Close") { dismiss() }
                    Spacer()
                    Button {
                        if let item = items.first(where: { $0.id == current }) {
                            GalleryStore.shared.exportToPhotos([item]) { ok in
                                message = ok ? "Copied to Photos" : "Could not copy"
                            }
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
            Button("Delete", role: .destructive) { deleteCurrent() }
        }
        .onChange(of: store.items) { _ in
            if items.isEmpty { dismiss() }
        }
    }

    private func deleteCurrent() {
        let list = items
        guard let idx = list.firstIndex(where: { $0.id == current }) else { return }
        let item = list[idx]
        let next: String? = idx + 1 < list.count ? list[idx + 1].id : (idx > 0 ? list[idx - 1].id : nil)
        GalleryStore.shared.delete(item)
        if let next = next { current = next } else { dismiss() }
    }
}

struct MediaPage: View {
    let item: GalleryItem
    @State private var image: UIImage?
    @State private var player = AVPlayer()

    var body: some View {
        ZStack {
            Color.black
            if item.isVideo {
                VideoPlayer(player: player)
            } else if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            }
        }
        .onAppear {
            if item.isVideo {
                if player.currentItem == nil {
                    player.replaceCurrentItem(with: AVPlayerItem(url: item.url))
                }
            } else if image == nil {
                ImageLoader.load(item.url, maxDimension: 2400) { image = $0 }
            }
        }
        .onDisappear { player.pause() }
    }
}
