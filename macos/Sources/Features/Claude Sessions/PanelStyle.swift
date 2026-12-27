import SwiftUI

/// Keep the terminal edge to edge, even while the sidebar is visible.
enum PanelStyle {
    static let hairline = Color(nsColor: .separatorColor)
    static let fieldFill = Color.primary.opacity(0.06)
    static let hoverFill = Color.primary.opacity(0.065)
    static let rowCornerRadius: CGFloat = 6
}

struct ClaudePanelLayout<Terminal: View>: View {
    @ObservedObject var model: ClaudeSessionsModel
    @ViewBuilder let terminal: Terminal

    var body: some View {
        HStack(spacing: 0) {
            ClaudeSessionsSidebar(model: model)
            terminal
        }
    }
}

/// A section's title with its controls on the trailing side, and a line of detail under it.
struct PanelHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    var subtitleHelp: String?
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                trailing
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
            .frame(height: 24)

            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(subtitleHelp ?? "")
            }
        }
        .padding(.horizontal, 2)
    }
}

/// A search field with a magnifying glass and a button that clears it.
struct PanelSearchField: View {
    @Binding var text: String
    let prompt: String
    let focusTerminal: () -> Void

    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focused)
                .accessibilityLabel(prompt)
                .onExitCommand {
                    if text.isEmpty {
                        focusTerminal()
                    } else {
                        text = ""
                    }
                }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
                .help("清除搜索")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(
            RoundedRectangle(cornerRadius: PanelStyle.rowCornerRadius, style: .continuous)
                .fill(PanelStyle.fieldFill))
        .overlay(
            RoundedRectangle(cornerRadius: PanelStyle.rowCornerRadius, style: .continuous)
                .strokeBorder(focused ? Color.accentColor : .clear, lineWidth: 1))
        .animation(.easeOut(duration: 0.12), value: focused)
    }
}

/// The background of a row in the panel's lists: highlighted while selected or hovered.
struct PanelRowBackground: View {
    var selected = false
    var hovered = false

    var body: some View {
        RoundedRectangle(cornerRadius: PanelStyle.rowCornerRadius, style: .continuous)
            .fill(selected ? Color.accentColor.opacity(0.15) : hovered ? PanelStyle.hoverFill : Color.clear)
    }
}
