import PulseCore
import SwiftUI

struct UpdateBanner: View {
    let release: Release
    let l: Language
    let focusUpdate: Bool
    var focusToken = 0
    let activate: (Updates.Destination) -> Void
    @State private var over = false
    @FocusState private var focus: Updates.Destination?

    var body: some View {
        let available = release.dmg != nil
        let hint = available ? l("Download Mac Pulse ") + release.version : l("File unavailable")
        HStack(spacing: 0) {
            Button {
                activate(.download)
            } label: {
                HStack {
                    if available {
                        Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(.blue)
                    }
                    VStack(alignment: .leading) {
                        Text(l("Version available ") + release.version).bold()
                        if !available { Text(hint).font(.caption) }
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 12).frame(maxHeight: .infinity).contentShape(Rectangle())
                    .background(.blue.opacity(over && available ? 0.15 : 0))
            }.onHover { over = $0 }.accessibilityLabel(hint).help(hint)
                .disabled(!available).focused($focus, equals: .download)
            Button {
                activate(.notes)
            } label: {
                HStack {
                    Text(l("What’s new"))
                    Image(systemName: "arrow.up.right")
                }.padding(.horizontal, 12).frame(maxHeight: .infinity).contentShape(Rectangle())
            }.foregroundStyle(.blue).accessibilityLabel(l("What’s new in ") + release.version)
                .focused($focus, equals: .notes)
        }.frame(height: available ? 44 : 58).buttonStyle(.plain)
            .background(.blue.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            .onAppear { if focusUpdate { focus = available ? .download : .notes } }
            .onChange(of: focusToken) { _, next in
                if next > 0 { focus = available ? .download : .notes }
            }
    }
}
