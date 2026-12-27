import ColoringKit
import PhotosUI
import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var gate: GatedAction?
    @State private var showSettings = false
    @State private var showGallery = false
    @State private var askName = false
    @State private var pendingName: String?
    @State private var photo: PhotosPickerItem?
    @State private var importing = false
    @State private var importFailed = false

    private let grid = [GridItem(.adaptive(minimum: 210, maximum: 320), spacing: 20)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                header
                if let warning = BuildInfo.current.expiryWarning {
                    Label(warning, systemImage: "clock.badge.exclamationmark")
                        .font(Theme.rounded(18, .semibold))
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.yellow.opacity(0.35), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                if !model.artworks.isEmpty {
                    recent
                }
                if !model.catalog.categories.isEmpty {
                    SectionTitle(text: "Pick a page", symbol: "book.fill")
                    categories
                }
                SectionTitle(text: "Magic pages", symbol: "wand.and.stars")
                magicPages
                SectionTitle(text: "Make your own", symbol: "paintpalette.fill")
                makeYourOwn
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
        .background(Theme.background.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: PageCatalog.Category.self) { category in
            CategoryView(category: category)
        }
        .navigationDestination(isPresented: $showGallery) {
            GalleryView()
        }
        .parentGate($gate)
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(
            isPresented: $askName,
            onDismiss: {
                if let name = pendingName {
                    pendingName = nil
                    model.openGenerated(.nameArt, text: name)
                }
            }
        ) {
            NameArtSheet { pendingName = $0 }
        }
        .onChange(of: photo) { _, item in
            importPhoto(item)
        }
        .overlay {
            if importing {
                ProgressView("Getting your picture…")
                    .padding(28)
                    .card()
            }
        }
        .alert("That picture couldn't be opened.", isPresented: $importFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            Image("Mascot")
                .resizable()
                .frame(width: 76, height: 76)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
                .accessibilityHidden(true)
            Text("Splotch")
                .font(Theme.rounded(54, .black))
                .foregroundStyle(Theme.ink)
            Spacer()
            Button {
                showGallery = true
            } label: {
                Label("My Art", systemImage: "photo.stack.fill")
                    .font(Theme.rounded(20, .bold))
                    .padding(.horizontal, 18)
                    .frame(height: 52)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(SquishyButtonStyle())
            Button {
                gate = GatedAction(reason: "Settings are for grown-ups.") { showSettings = true }
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .frame(width: 52, height: 52)
                    .background(Color.white, in: Circle())
                    .foregroundStyle(Theme.ink)
                    .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
            }
            .buttonStyle(SquishyButtonStyle())
            .accessibilityLabel("Grown-up settings")
        }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionTitle(text: "Keep coloring", symbol: "paintbrush.pointed.fill")
                Spacer()
                Button("See all") { showGallery = true }
                    .font(Theme.rounded(18, .bold))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 18) {
                    ForEach(model.artworks.prefix(12)) { artwork in
                        Button {
                            model.open(artwork: artwork)
                        } label: {
                            ArtworkCard(artwork: artwork)
                                .frame(width: 190)
                        }
                        .buttonStyle(SquishyButtonStyle())
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 4)
            }
        }
    }

    private var categories: some View {
        LazyVGrid(columns: grid, spacing: 20) {
            ForEach(model.catalog.categories) { category in
                NavigationLink(value: category) {
                    CategoryTile(category: category)
                }
                .buttonStyle(SquishyButtonStyle())
            }
        }
    }

    private var magicPages: some View {
        LazyVGrid(columns: grid, spacing: 20) {
            ForEach(PageGenerator.allCases) { generator in
                Button {
                    if generator.needsText {
                        askName = true
                    } else {
                        model.openGenerated(generator)
                    }
                } label: {
                    PageCard(
                        title: generator.title,
                        subtitle: generator.needsText ? "Type a name" : "New every time!",
                        thumbnail: model.thumbnail(for: generator)
                    )
                }
                .buttonStyle(SquishyButtonStyle())
            }
        }
    }

    private var makeYourOwn: some View {
        LazyVGrid(columns: grid, spacing: 20) {
            Button {
                model.openBlank()
            } label: {
                ActionCard(symbol: "scribble.variable", title: "Blank page", subtitle: "Draw anything!", color: .orange)
            }
            .buttonStyle(SquishyButtonStyle())

            PhotosPicker(selection: $photo, matching: .images) {
                ActionCard(symbol: "photo.on.rectangle.angled", title: "Use a picture", subtitle: "Color a printable", color: .teal)
            }
            .buttonStyle(SquishyButtonStyle())
        }
    }

    private func importPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        photo = nil
        importing = true
        Task {
            let data = try? await item.loadTransferable(type: Data.self)
            let png = await Task.detached(priority: .userInitiated) {
                data.flatMap { ImageImport.normalizedPNG(from: $0) }
            }.value
            importing = false
            if let png {
                model.openImported(png: png)
            } else {
                importFailed = true
            }
        }
    }
}

// MARK: - Pieces

struct SectionTitle: View {
    let text: String
    let symbol: String

    var body: some View {
        Label(text, systemImage: symbol)
            .font(Theme.rounded(28, .heavy))
            .foregroundStyle(Theme.ink)
    }
}

struct CategoryTile: View {
    let category: PageCatalog.Category
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let first = category.pages.first {
                ThumbnailView(thumbnail: model.thumbnail(for: first))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            HStack(spacing: 8) {
                Image(systemName: category.symbol)
                    .font(.system(size: 20, weight: .bold))
                Text(category.title)
                    .font(Theme.rounded(21, .heavy))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .foregroundStyle(Theme.ink)
        }
        .padding(14)
        .background(Color(hex: category.color).opacity(0.38), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

struct PageCard: View {
    let title: String
    var subtitle: String?
    let thumbnail: Thumbnail

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ThumbnailView(thumbnail: thumbnail)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(title)
                .font(Theme.rounded(19, .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            if let subtitle {
                Text(subtitle)
                    .font(Theme.rounded(15, .medium))
                    .foregroundStyle(Theme.subtle)
            }
        }
        .padding(12)
        .card()
    }
}

struct ActionCard: View {
    let symbol: String
    let title: String
    let subtitle: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(color.opacity(0.14))
                .aspectRatio(1, contentMode: .fit)
                .overlay(
                    Image(systemName: symbol)
                        .font(.system(size: 72, weight: .semibold))
                        .foregroundStyle(color)
                )
            Text(title)
                .font(Theme.rounded(19, .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            Text(subtitle)
                .font(Theme.rounded(15, .medium))
                .foregroundStyle(Theme.subtle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .card()
    }
}

struct ArtworkCard: View {
    let artwork: ArtworkMeta
    var showsDate = false
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ThumbnailView(thumbnail: model.thumbnail(for: artwork))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(artwork.title)
                .font(Theme.rounded(17, .bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
            if showsDate {
                Text(artwork.updatedAt, format: .relative(presentation: .named))
                    .font(.subheadline)
                    .foregroundStyle(Theme.subtle)
            }
        }
        .padding(10)
        .card(cornerRadius: 22)
    }
}
