import SwiftUI
import AppKit

struct ToolbarActions {
    var undo: () -> Void
    var redo: () -> Void
    var pin: () -> Void
    var copy: () -> Void
    var copyText: () -> Void
    var save: () -> Void
}

struct ToolbarView: View {
    @ObservedObject var state: EditorState
    let actions: ToolbarActions

    static let height: CGFloat = 46

    private let swatches: [NSColor] = [
        NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1),
        NSColor(srgbRed: 1.0, green: 0.8, blue: 0.0, alpha: 1),
        NSColor(srgbRed: 0.2, green: 0.78, blue: 0.35, alpha: 1),
        NSColor(srgbRed: 0.0, green: 0.48, blue: 1.0, alpha: 1),
        NSColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1),
        NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 1)
    ]

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(Tool.allCases) { tool in
                    toolButton(tool)
                }
            }

            Divider().frame(height: 22)

            HStack(spacing: 5) {
                ForEach(0..<swatches.count, id: \.self) { index in
                    swatchButton(swatches[index])
                }
                ColorPicker("", selection: colorBinding, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 28)
                    .help("Custom color")
            }

            Divider().frame(height: 22)

            Slider(value: $state.lineWidth, in: 2...12)
                .frame(width: 70)
                .controlSize(.small)
                .help("Thickness and text size")

            Spacer(minLength: 8)

            HStack(spacing: 2) {
                iconButton("arrow.uturn.backward", help: "Undo (⌘Z)", action: actions.undo)
                iconButton("arrow.uturn.forward", help: "Redo (⇧⌘Z)", action: actions.redo)
                backdropMenu
                iconButton("text.viewfinder", help: "Copy the text in the image (⇧⌘C)", action: actions.copyText)
                iconButton("pin", help: "Pin on screen (⌘P)", action: actions.pin)
                iconButton("square.and.arrow.down", help: "Save (⌘S)", action: actions.save)
            }

            Button(action: actions.copy) {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .fixedSize()
            .help("Copy and close (⌘C)")
        }
        .padding(.horizontal, 10)
        .frame(height: ToolbarView.height)
        .background(.bar)
    }

    private var backdropMenu: some View {
        Menu {
            Button("No Backdrop") {
                state.backdropIndex = -1
            }
            Divider()
            ForEach(0..<Backdrop.presets.count, id: \.self) { index in
                Button(Backdrop.presets[index].name) {
                    state.backdropIndex = index
                }
            }
        } label: {
            Image(systemName: state.backdropIndex >= 0 ? "rectangle.inset.filled" : "rectangle.dashed")
                .font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Backdrop")
    }

    private var colorBinding: Binding<Color> {
        return Binding<Color>(
            get: { Color(nsColor: state.color) },
            set: { newValue in
                state.color = NSColor(newValue).usingColorSpace(.sRGB) ?? NSColor(newValue)
            }
        )
    }

    private func toolButton(_ tool: Tool) -> some View {
        let isSelected = state.tool == tool
        return Button {
            state.tool = tool
        } label: {
            Image(systemName: tool.symbolName)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 28)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isSelected ? Color.accentColor : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tool.title)
    }

    private func swatchButton(_ color: NSColor) -> some View {
        let isSelected = state.color == color
        return Button {
            state.color = color
        } label: {
            Circle()
                .fill(Color(nsColor: color))
                .frame(width: 16, height: 16)
                .overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1))
                .padding(3)
                .overlay(
                    Circle().stroke(Color.accentColor, lineWidth: isSelected ? 2 : 0)
                )
        }
        .buttonStyle(.plain)
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
