import AppKit
import SwiftUI

extension OneFocusStyle {
    var nativeFont: NSFont { .systemFont(ofSize: pointSize, weight: emphasized ? .semibold : .regular) }
    var previewFont: Font { .system(size: pointSize, weight: emphasized ? .semibold : .regular) }
}

@MainActor
private enum OneFocusPreviewAsset {
    static let icon: NSImage? = {
        guard let url = Bundle.main.url(forResource:"MendMenuBarTemplate",withExtension:"png") else { return nil }
        return NSImage(contentsOf:url)
    }()
}

struct OneFocusSettings: View {
    @ObservedObject var controller: OneThingFeature
    @State private var draft = ""
    @FocusState private var editing: Bool

    private var normalized: String { OneThingFeature.normalize(draft) }
    private var dirty: Bool { normalized != controller.text }
    private var accent: Color { Color(nsColor: controller.accentColor) }
    private var priorityColor: Color { controller.tint == .accent ? accent : .primary }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            preview
            VStack(alignment: .leading, spacing: 8) {
                Text("Your priority").font(.headline)
                HStack(spacing: 8) {
                    TextField("What matters most today?", text: $draft)
                        .textFieldStyle(.roundedBorder).focused($editing)
                        .onSubmit(save)
                    Button("Save", action: save).buttonStyle(.borderedProminent).disabled(!dirty)
                    Button("Clear") { controller.clear(); draft = "" }
                        .buttonStyle(.bordered).disabled(draft.isEmpty && controller.text.isEmpty)
                }
                Text("Keep one thing in sight. No lists, no extra workflow.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            Toggle("Show priority in menu bar", isOn: Binding(get: { controller.visible }, set: controller.setVisible))
            Text("Hiding the priority keeps it saved and leaves the Mend icon available.")
                .font(.caption).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 12) {
                Text("Appearance").font(.headline)
                HStack(spacing: 8) {
                    ForEach(OneFocusStyle.allCases) { style in
                        Button { controller.setStyle(style) } label: {
                            VStack(spacing: 9) {
                                HStack(spacing: 5) {
                                    Image(systemName: "scope").font(.system(size: 12))
                                    Text(style == .compact ? "Focus…" : "Focus today").font(style.previewFont).foregroundStyle(priorityColor)
                                }.frame(maxWidth: .infinity, minHeight: 34)
                                HStack(spacing: 4) {
                                    Text(style.title).font(.caption.weight(.medium))
                                    if controller.style == style { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundStyle(Color.accentColor) }
                                }
                            }.padding(9).frame(maxWidth: .infinity)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(controller.style == style ? Color.accentColor : Color.primary.opacity(0.10), lineWidth: controller.style == style ? 2 : 1))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(controller.style == style ? .isSelected : [])
                    }
                }
                HStack {
                    Text("Text color").font(.subheadline)
                    Spacer()
                    ForEach(OneFocusTint.allCases) { tint in
                        Button { controller.setTint(tint) } label: {
                            HStack(spacing: 6) {
                                Circle().fill(tint == .system ? Color.primary : accent).frame(width: 11, height: 11)
                                Text(tint.title)
                                if controller.tint == tint { Image(systemName: "checkmark").font(.caption2.weight(.bold)) }
                            }.font(.caption).padding(.horizontal, 10).padding(.vertical, 7)
                            .background(controller.tint == tint ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05), in: Capsule())
                        }.buttonStyle(.plain).accessibilityAddTraits(controller.tint == tint ? .isSelected : [])
                    }
                }
                if controller.tint == .accent {
                    HStack {
                        ColorPicker("Accent color", selection: Binding(
                            get: { accent },
                            set: { controller.setCustomAccent(NSColor($0)) }
                        ), supportsOpacity: false)
                        Spacer()
                        Button("Use macOS accent") { controller.setCustomAccent(nil) }
                            .buttonStyle(.bordered).controlSize(.small)
                            .disabled(controller.customAccent == nil)
                    }
                    Text(controller.customAccent.map { "Custom color · " + $0.hex } ?? "Follows the macOS accent color.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.disabled(!controller.visible).opacity(controller.visible ? 1 : 0.58)
        }
        .onAppear { draft = controller.text }
        .onChange(of: controller.text) { _, value in draft = value }
    }

    private func save() { controller.setPriority(draft); draft = controller.text; editing = false }

    private var preview: some View {
        let display = OneThingFeature.displayText(normalized, style: controller.style, visible: controller.visible)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Menu bar preview").font(.caption.weight(.semibold))
                Spacer()
                if dirty { Text("Unsaved preview").font(.caption).foregroundStyle(.secondary) }
            }
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    Image(systemName: "apple.logo")
                    Text("Finder").fontWeight(.semibold)
                    Spacer(minLength: 4)
                    if let icon = OneFocusPreviewAsset.icon {
                        Image(nsImage: icon).renderingMode(.template).resizable().scaledToFit().frame(width: 19, height: 19)
                    } else { Text("M").fontWeight(.bold) }
                    if !display.isEmpty {
                        Text("·  " + display)
                            .font(controller.style.previewFont)
                            .foregroundStyle(priorityColor)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    Image(systemName: "wifi")
                    Text("9:41").fixedSize()
                }.font(.system(size: 12)).padding(.horizontal, 12).frame(height: 32)
                    .background(.regularMaterial)
                VStack(spacing: 8) {
                    Image(systemName: controller.visible ? "scope" : "eye.slash").font(.system(size: 30, weight: .light))
                        .foregroundStyle(.secondary)
                    Text(!controller.visible ? "Priority hidden" : display.isEmpty ? "Set a priority to get started" : "One thing at a time.")
                        .font(.subheadline.weight(.medium))
                }.frame(maxWidth: .infinity, minHeight: 100)
                .background(Color(nsColor: .controlBackgroundColor))
            }.clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.10)))
        }.accessibilityLabel("OneFocus menu bar preview")
    }
}
