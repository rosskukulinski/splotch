import ColoringKit
import SwiftUI

struct CategoryView: View {
    let category: PageCatalog.Category
    @Environment(AppModel.self) private var model

    private let grid = [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 22)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: grid, spacing: 22) {
                ForEach(category.pages) { page in
                    Button {
                        model.open(page: page)
                    } label: {
                        PageCard(
                            title: page.title,
                            subtitle: page.difficulty.label,
                            thumbnail: model.thumbnail(for: page)
                        )
                    }
                    .buttonStyle(SquishyButtonStyle())
                }
            }
            .padding(28)
        }
        .background(
            ZStack {
                Theme.background
                Color(hex: category.color).opacity(0.16)
            }
            .ignoresSafeArea()
        )
        .navigationTitle(category.title)
    }
}

extension PageCatalog.Difficulty {
    var label: String {
        switch self {
        case .easy: return "★ Easy"
        case .medium: return "★★ Medium"
        case .detailed: return "★★★ Detailed"
        }
    }
}

struct GalleryView: View {
    @Environment(AppModel.self) private var model
    @State private var gate: GatedAction?

    private let grid = [GridItem(.adaptive(minimum: 200, maximum: 300), spacing: 22)]

    var body: some View {
        ScrollView {
            if model.artworks.isEmpty {
                ContentUnavailableView(
                    "No pictures yet",
                    systemImage: "paintbrush.pointed",
                    description: Text("Pick a page and start coloring!")
                )
                .padding(.top, 80)
            } else {
                LazyVGrid(columns: grid, spacing: 22) {
                    ForEach(model.artworks) { artwork in
                        Button {
                            model.open(artwork: artwork)
                        } label: {
                            ArtworkCard(artwork: artwork, showsDate: true)
                        }
                        .buttonStyle(SquishyButtonStyle())
                        .contextMenu {
                            Button {
                                model.duplicate(artwork)
                            } label: {
                                Label("Make a copy", systemImage: "plus.square.on.square")
                            }
                            Button(role: .destructive) {
                                gate = GatedAction(reason: "Delete “\(artwork.title)”? This can't be undone.") {
                                    model.delete(artwork)
                                }
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(28)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("My Art")
        .parentGate($gate)
    }
}

struct NameArtSheet: View {
    let onCreate: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 26) {
            Text("What should your page say?")
                .font(Theme.rounded(30, .heavy))
                .multilineTextAlignment(.center)
            TextField("Your name", text: $text)
                .font(Theme.rounded(44, .heavy))
                .multilineTextAlignment(.center)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .padding(.vertical, 14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .focused($focused)
                .onSubmit(create)
                .onChange(of: text) { _, newValue in
                    if newValue.count > 24 { text = String(newValue.prefix(24)) }
                }
            HStack(spacing: 16) {
                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                Button("Make my page", action: create)
                    .buttonStyle(.borderedProminent)
                    .disabled(trimmed.isEmpty)
            }
            .controlSize(.large)
        }
        .padding(36)
        .presentationDetents([.medium])
        .onAppear { focused = true }
    }

    private func create() {
        guard !trimmed.isEmpty else { return }
        onCreate(trimmed)
        dismiss()
    }
}

struct SettingsView: View {
    @AppStorage(SettingsKey.pencilOnly) private var pencilOnly = false
    @AppStorage(SettingsKey.magicLines) private var magicLines = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private let build = BuildInfo.current

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Apple Pencil only", isOn: $pencilOnly)
                    Toggle("Magic lines on for new pages", isOn: $magicLines)
                } header: {
                    Text("Coloring")
                } footer: {
                    Text(
                        "With Apple Pencil only, fingers move and zoom the page instead of coloring. Magic lines keep crayon strokes inside the shape where they start."
                    )
                }

                Section {
                    LabeledContent("Version", value: build.versionString)
                    if let expiresAt = build.expiresAt {
                        LabeledContent("Works until", value: expiresAt.formatted(date: .long, time: .omitted))
                    }
                    if let updateURL = build.updateURL {
                        Button("Get the latest version") { openURL(updateURL) }
                    }
                } header: {
                    Text("This copy of Splotch")
                } footer: {
                    Text(
                        "Splotch is free and open source: no ads, no accounts, no tracking, and nothing leaves this iPad unless you share it."
                    )
                }
            }
            .navigationTitle("Grown-up Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
