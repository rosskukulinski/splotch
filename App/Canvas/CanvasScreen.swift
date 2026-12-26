import ColoringKit
import SwiftUI
import UIKit

struct CanvasScreen: View {
    @Bindable var controller: CanvasController
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage(SettingsKey.pencilOnly) private var pencilOnly = false
    @State private var gate: GatedAction?
    @State private var share: ShareItem?
    @State private var confirmClear = false
    @State private var closing = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            HStack(spacing: 0) {
                ToolRail(controller: controller)
                canvasArea
            }
            PaletteBar(controller: controller)
        }
        .background(Theme.workspace.ignoresSafeArea())
        .task { await controller.load() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { controller.saveBeforeSuspending() }
        }
        .parentGate($gate)
        .sheet(item: $share) { item in
            ShareSheetView(item: item)
        }
        .confirmationDialog("Start over?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Erase everything", role: .destructive) { controller.clearAll() }
        } message: {
            Text("You can still undo this.")
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: close) {
                Label("Done", systemImage: "house.fill")
                    .font(Theme.rounded(19, .bold))
                    .padding(.horizontal, 16)
                    .frame(height: 48)
                    .background(Theme.accent, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(SquishyButtonStyle())
            .disabled(closing)

            if sizeClass != .compact {
                Text(controller.title)
                    .font(Theme.rounded(22, .heavy))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .padding(.leading, 6)
            }

            Spacer(minLength: 8)

            if controller.hasLineArt {
                MagicLinesToggle(isOn: $controller.stayInLines, compact: sizeClass == .compact)
            }
            ChromeButton(symbol: "arrow.uturn.backward", label: "Undo", enabled: controller.canUndo) { controller.undo() }
            ChromeButton(symbol: "arrow.uturn.forward", label: "Redo", enabled: controller.canRedo) { controller.redo() }
            ChromeButton(symbol: "arrow.down.right.and.arrow.up.left", label: "Fit page") { controller.zoomToFit() }
            ChromeButton(symbol: "trash", label: "Start over") { confirmClear = true }
            ChromeButton(symbol: "square.and.arrow.up", label: "Share") {
                gate = GatedAction(reason: "Share or save this picture.") { startShare() }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var canvasArea: some View {
        ZStack {
            CanvasView(controller: controller, pencilOnly: pencilOnly)
            switch controller.phase {
            case .loading:
                ProgressView()
                    .controlSize(.large)
            case .ready:
                EmptyView()
            case .failed(let message):
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(Theme.rounded(20, .semibold))
                    Button("Go back") { model.closeCanvas() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(32)
                .card()
            }
        }
    }

    private func close() {
        closing = true
        Task {
            await controller.saveNow()
            model.closeCanvas()
        }
    }

    private func startShare() {
        Task {
            if let image = await controller.renderForSharing() {
                share = ShareItem(image: image, title: controller.title)
            }
        }
    }
}

// MARK: - Chrome

private struct ChromeButton: View {
    let symbol: String
    let label: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 21, weight: .semibold))
                .frame(width: 50, height: 48)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundStyle(Theme.ink)
                .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
        }
        .buttonStyle(SquishyButtonStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}

private struct MagicLinesToggle: View {
    @Binding var isOn: Bool
    var compact = false

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            Group {
                if compact {
                    Image(systemName: "wand.and.stars")
                } else {
                    Label(isOn ? "Magic lines on" : "Magic lines off", systemImage: "wand.and.stars")
                }
            }
                .font(Theme.rounded(17, .bold))
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(isOn ? Color.purple : Color.white, in: Capsule())
                .foregroundStyle(isOn ? Color.white : Theme.ink)
                .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
        }
        .buttonStyle(SquishyButtonStyle())
        .accessibilityLabel(isOn ? "Magic lines on" : "Magic lines off")
        .accessibilityHint("Keeps your coloring inside the lines")
    }
}

extension BrushKind {
    var symbol: String {
        switch self {
        case .crayon: return "scribble.variable"
        case .marker: return "highlighter"
        case .pencil: return "pencil"
        case .paint: return "paintbrush.pointed.fill"
        case .rainbow: return "rainbow"
        case .glitter: return "sparkles"
        case .eraser: return "eraser.fill"
        }
    }
}

struct ToolRail: View {
    let controller: CanvasController
    private let brushes: [BrushKind] = [.crayon, .marker, .pencil, .paint, .rainbow, .glitter]

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 7) {
                ToolButton(symbol: "drop.fill", title: "Fill", tint: controller.color, selected: controller.tool == .fill) {
                    controller.select(.fill)
                }
                ForEach(brushes) { kind in
                    ToolButton(
                        symbol: kind.symbol,
                        title: kind.displayName,
                        tint: kind == .rainbow ? nil : controller.color,
                        selected: controller.tool == .brush(kind)
                    ) {
                        controller.select(.brush(kind))
                    }
                }
                ToolButton(symbol: "star.fill", title: "Stamps", tint: controller.color, selected: controller.tool == .stamp) {
                    controller.select(.stamp)
                }
                ToolButton(symbol: "eraser.fill", title: "Eraser", tint: nil, selected: controller.tool == .brush(.eraser)) {
                    controller.select(.brush(.eraser))
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 10)
        }
        .frame(width: 96)
    }
}

private struct ToolButton: View {
    let symbol: String
    let title: String
    /// The current color, for tools that paint with it.
    let tint: RGBA8?
    let selected: Bool
    let action: () -> Void

    private var background: Color {
        guard selected else { return .white }
        return tint.map { Color($0) } ?? Theme.accent
    }

    private var foreground: Color {
        guard selected else { return Theme.ink }
        guard let tint else { return .white }
        return tint.luminance > 0.62 ? Theme.ink : .white
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .frame(height: 26)
                Text(title)
                    .font(Theme.rounded(12, .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: 74, height: 58)
            .background(background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? Theme.ink.opacity(0.85) : Color.clear, lineWidth: 3)
            )
            .foregroundStyle(foreground)
            .shadow(color: .black.opacity(0.07), radius: 4, y: 2)
        }
        .buttonStyle(SquishyButtonStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PaletteBar: View {
    @Bindable var controller: CanvasController
    @State private var customColor = Color(red: 0.55, green: 0.35, blue: 0.95)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Palettes.all) { palette in
                        let selected = controller.palette.id == palette.id
                        Button(palette.name) { controller.palette = palette }
                            .font(Theme.rounded(15, .bold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(selected ? Theme.ink : Color.white, in: Capsule())
                            .foregroundStyle(selected ? Color.white : Theme.ink)
                            .buttonStyle(SquishyButtonStyle())
                    }
                }
                .padding(.horizontal, 18)
            }

            HStack(spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(controller.palette.colors) { named in
                            Swatch(color: named.color, selected: controller.color == named.color) {
                                controller.select(color: named.color)
                            }
                            .accessibilityLabel(named.name)
                        }
                        ColorPicker("More colors", selection: $customColor, supportsOpacity: false)
                            .labelsHidden()
                            .scaleEffect(1.35)
                            .frame(width: 52, height: 52)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 6)
                }
                .opacity(controller.tool.usesColor ? 1 : 0.5)

                if controller.tool == .stamp {
                    StampPicker(selection: $controller.stamp, color: controller.color)
                }
                SizePicker(selection: $controller.size)
                    .padding(.trailing, 18)
            }
        }
        .padding(.vertical, 10)
        .background(
            Color.white.opacity(0.92)
                .shadow(color: .black.opacity(0.06), radius: 6, y: -2)
                .ignoresSafeArea(edges: .bottom)
        )
        .onChange(of: customColor) { _, newValue in
            controller.select(color: RGBA8(newValue))
        }
    }
}

private struct Swatch: View {
    let color: RGBA8
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(Color(color))
                .frame(width: 46, height: 46)
                .overlay(Circle().strokeBorder(Color.black.opacity(0.12), lineWidth: 1))
                .padding(4)
                .overlay(Circle().strokeBorder(selected ? Theme.ink : Color.clear, lineWidth: 3.5))
                .scaleEffect(selected ? 1.08 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: selected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SizePicker: View {
    @Binding var selection: BrushSize

    var body: some View {
        HStack(spacing: 4) {
            ForEach(BrushSize.allCases) { size in
                Button {
                    selection = size
                } label: {
                    Circle()
                        .fill(Theme.ink)
                        .frame(width: size.dotDiameter, height: size.dotDiameter)
                        .frame(width: 44, height: 44)
                        .background(selection == size ? Color.white : Color.clear, in: Circle())
                        .overlay(Circle().strokeBorder(selection == size ? Theme.ink : Color.clear, lineWidth: 2.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(["Small", "Medium", "Large", "Huge"][size.rawValue])
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.6), in: Capsule())
    }
}

private struct StampPicker: View {
    @Binding var selection: StampShape
    let color: RGBA8

    var body: some View {
        HStack(spacing: 4) {
            ForEach(StampShape.allCases) { shape in
                Button {
                    selection = shape
                } label: {
                    StampGlyph(shape: shape)
                        .fill(Color(color))
                        .overlay(StampGlyph(shape: shape).stroke(Theme.ink.opacity(0.5), lineWidth: 1))
                        .frame(width: 30, height: 30)
                        .frame(width: 44, height: 44)
                        .background(selection == shape ? Color.white : Color.clear, in: Circle())
                        .overlay(Circle().strokeBorder(selection == shape ? Theme.ink : Color.clear, lineWidth: 2.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(shape.displayName)
            }
        }
        .padding(4)
        .background(Color.white.opacity(0.6), in: Capsule())
    }
}

// MARK: - Sharing

struct ShareItem: Identifiable {
    let id = UUID()
    let image: UIImage
    let title: String
}

struct ShareSheetView: View {
    let item: ShareItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                Image(uiImage: item.image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.15), radius: 12, y: 6)
                    .frame(maxHeight: 520)
                ShareLink(
                    item: Image(uiImage: item.image),
                    preview: SharePreview(item.title, image: Image(uiImage: item.image))
                ) {
                    Label("Share or Save to Photos", systemImage: "square.and.arrow.up")
                        .font(.title3.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(32)
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
