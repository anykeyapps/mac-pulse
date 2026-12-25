import AppKit
import PulseCore
import SwiftUI

struct SupportLink: View {
    enum Placement { case about, sidebar }

    private static let destination = URL(string: "https://github.com/sponsors/anykeyapps")!
    let l: Language
    let placement: Placement
    @State private var hovered = false

    var body: some View {
        let title = l("Support Mac Pulse")
        let description = l("Support Mac Pulse via GitHub Sponsors")
        Link(destination: Self.destination) {
            switch placement {
            case .about:
                VStack(spacing: 5) {
                    HStack(spacing: 6) {
                        heart
                        Text(title).fontWeight(.medium)
                        arrow
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(.primary.opacity(hovered ? 0.13 : 0.07), in: Capsule())
                    Text(verbatim: "GitHub Sponsors").font(.caption).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            case .sidebar:
                HStack(spacing: 7) {
                    heart
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).lineLimit(1).allowsTightening(true).minimumScaleFactor(0.8)
                        HStack(spacing: 3) {
                            Text(verbatim: "GitHub Sponsors")
                            arrow
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 8).padding(.trailing, 4)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(.primary.opacity(hovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(description)
        .help(description)
    }

    private var heart: some View {
        Image(systemName: "heart").foregroundStyle(.pink).accessibilityHidden(true)
    }

    private var arrow: some View {
        Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
    }
}

struct AboutView: View {
    var c: Coordinator?
    let updates: Updates

    private var l: Language { c?.l ?? Language("en") }

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().frame(width: 112, height: 112).accessibilityHidden(true)
            Text("Mac Pulse").font(.system(size: 24, weight: .bold)).padding(.top, 4)
            Text(l("Version ") + updates.version).foregroundStyle(.secondary).padding(.top, 4)
            HStack(spacing: 3) {
                Text(l("Made by"))
                Link("AnyKey", destination: URL(string: "https://anykey.sh")!).fontWeight(.semibold)
            }.padding(.top, 16)
            Link(l("Release notes"), destination: updates.current ?? Release.latestNotes).padding(.top, 8)
            SupportLink(l: l, placement: .about).padding(.top, 16)
            Text(verbatim: "© 2026 Aleksandr Cherniavskii")
                .font(.callout).foregroundStyle(.secondary).padding(.top, 18)
        }
        .frame(width: 320)
        .padding(.top, 28)
        .padding(.bottom, 24)
        .background(AboutWindowTitleSync(title: l("About Mac Pulse")))
    }
}

private struct AboutWindowTitleSync: NSViewRepresentable {
    let title: String
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.window?.title = title
    }
}
