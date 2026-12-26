import PulseCore
import SwiftUI

func membership<T: Hashable & Sendable>(
    _ set: Binding<Set<T>>, _ key: T, invert: Bool = false
) -> Binding<Bool> {
    Binding(
        get: { set.wrappedValue.contains(key) != invert },
        set: { on in
            if on != invert { set.wrappedValue.insert(key) } else { set.wrappedValue.remove(key) }
        })
}

struct MenuSettings: View {
    @Bindable var c: Coordinator
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var scale
    @State var expanded: Set<Provider>
    var l: Language { c.l }

    init(c: Coordinator, expanded: Set<Provider> = []) {
        self.c = c
        self._expanded = State(initialValue: expanded)
    }

    var order: [MenuMetric] {
        let installed = c.installed
        return c.prefs.menu.order.filter { $0.provider.map(installed.contains) ?? true }
    }

    var body: some View {
        let options = c.prefs.menu
        let groups = MenuLayout.groups(
            c.mac, c.visible, c.prefs, c.policy, at: c.displayTime, contrast: contrast == .increased)
        let image = MenuDrawing(style: options.style, scale: scale).image(groups, limit: options.width)
        VStack(alignment: .leading, spacing: 12) {
            Image(nsImage: image).resizable().scaledToFit()
                .frame(maxWidth: image.size.width).frame(height: image.size.height)
                .accessibilityLabel(groups.map(\.speech).joined(separator: ", ")).padding(12)
                .frame(maxWidth: .infinity).background(
                    .blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
            HStack {
                Text(String(Int(image.size.width)) + " pt").monospacedDigit()
                Spacer()
                Picker(l("Width"), selection: $c.prefs.menu.width) {
                    Text(l("Standard")).tag(420.0)
                    Text(l("Compact")).tag(240.0)
                    Text(l("Wide")).tag(800.0)
                }.fixedSize()
            }
            HStack {
                Text(l("Metrics")).font(.headline)
                Spacer()
                Button(l("Defaults")) { c.prefs.menu = MenuOptions() }.buttonStyle(.link)
            }
            Card { metricRows }
            Text(l("Drag a row by its handle to reorder.")).font(.caption).foregroundStyle(.secondary)
            Text(l("Quota display")).font(.headline)
            HStack {
                ForEach(Style.allCases, id: \.self) { style in
                    let selected = options.style == style
                    let title = style == .bars ? l("Bars") : style == .rings ? l("Rings") : l("Percentages")
                    Button {
                        c.prefs.menu.style = style
                    } label: {
                        VStack {
                            Image(
                                nsImage: MenuDrawing(style: style, scale: scale).image(
                                    [],
                                    example: [
                                        QuotaWindow(minutes: 300, used: 36)!,
                                        QuotaWindow(minutes: 10080, used: 68)!,
                                    ])
                            ).frame(maxWidth: .infinity, minHeight: 50)
                                .background(.background, in: RoundedRectangle(cornerRadius: 9)).overlay(
                                    RoundedRectangle(cornerRadius: 9).stroke(
                                        selected ? Color.accentColor : Color.secondary.opacity(0.25),
                                        lineWidth: selected ? 2 : 1))
                            Label(title, systemImage: selected ? "largecircle.fill.circle" : "circle")
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(
                        selected ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder private var metricRows: some View {
        // SwiftUI 8 introduces stack reordering. The macOS 26 SDK has no declarations for it.
        #if MACOS26_SDK
            localDragRows
        #else
            if #available(macOS 27.0, *) {
                VStack(spacing: 4) {
                    ForEach(order) { key in
                        metricRow(key)
                    }.reorderable()
                }.reorderContainer(for: MenuMetric.self) { change in
                    switch change.destination.position {
                    case .before(let target): reorder(change.sources, before: target)
                    case .end: reorder(change.sources, before: nil)
                    }
                }
            } else {
                localDragRows
            }
        #endif
    }

    var localDragRows: some View {
        LocalDragRows(order: order, canDrop: canDrop, drop: drop) { key, dragging in
            metricRow(key, dragging: dragging)
        }
    }

    private func metricRow(_ key: MenuMetric, dragging: Binding<MenuMetric?>? = nil) -> some View {
        let hint = key.provider.flatMap(c.signInHint)
        let enabled = hint == nil
        return MetricRow { over in
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(over ? Color.accentColor : .secondary)
                    .frame(width: 23, height: 24).contentShape(Rectangle())
                    .opacity(enabled ? 1 : 0).accessibilityHidden(!enabled)
                    .focusable(enabled)
                    .onKeyPress(.upArrow) { step(key, -1) }
                    .onKeyPress(.downArrow) { step(key, 1) }
                    .accessibilityLabel(l("Reorder") + " " + key.name(l))
                    .accessibilityAction(named: Text(l("Move up"))) { _ = step(key, -1) }
                    .accessibilityAction(named: Text(l("Move down"))) { _ = step(key, 1) }
                    .modifier(MetricDragHandle(key: key, language: l, dragging: enabled ? dragging : nil))
                if let p = key.provider {
                    p.icon(size: 14).frame(width: 22)
                    if let hint {
                        Text(key.name(l))
                        Text(hint).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Button {
                            if expanded.contains(p) { expanded.remove(p) } else { expanded.insert(p) }
                        } label: {
                            Label(
                                key.name(l),
                                systemImage: expanded.contains(p) ? "chevron.down" : "chevron.right")
                        }.buttonStyle(.plain)
                    }
                } else {
                    Image(systemName: key.symbol).frame(width: 22)
                    Text(key.name(l))
                    if key == .swap {
                        Text(l("from ") + String(MenuLayout.swapThresholdMB) + " mb")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if key == .ram { Toggle("%", isOn: $c.prefs.menu.ramPercent).toggleStyle(.checkbox) }
                Toggle(key.name(l), isOn: enabled ? membership($c.prefs.menu.shown, key) : .constant(false))
                    .labelsHidden()
            }
            if enabled, let p = key.provider, expanded.contains(p) {
                HStack(spacing: 18) {
                    Toggle(l("5h"), isOn: membership($c.prefs.menu.hideShort, p, invert: true))
                    Toggle(l("Week"), isOn: membership($c.prefs.menu.hideWeek, p, invert: true))
                }.toggleStyle(.checkbox).padding(.leading, 61).padding(.bottom, 3)
            }
        }.disabled(!enabled).moveDisabled(!enabled)
    }

    private func reorder(_ sources: [MenuMetric], before target: MenuMetric?) {
        guard sources.allSatisfy({ $0.provider.map(c.authorized.contains) ?? true }) else { return }
        let visible = order
        c.prefs.menu.move(sources, before: target, visible: visible)
    }

    func canDrop(_ source: MenuMetric, on row: MenuMetric, edge: MetricDropEdge) -> Bool {
        guard source.provider.map(c.authorized.contains) ?? true else { return false }
        let visible = order
        guard let from = visible.firstIndex(of: source), let to = visible.firstIndex(of: row) else {
            return false
        }
        let slot = edge == .before ? to : to + 1
        return slot != from && slot != from + 1
    }

    func drop(_ source: MenuMetric, on row: MenuMetric, edge: MetricDropEdge) {
        guard canDrop(source, on: row, edge: edge) else { return }
        let visible = order
        guard let index = visible.firstIndex(of: row) else { return }
        let next = edge == .before ? index : index + 1
        reorder([source], before: visible.indices.contains(next) ? visible[next] : nil)
    }

    private func step(_ key: MenuMetric, _ direction: Int) -> KeyPress.Result {
        let visible = order
        guard let from = visible.firstIndex(of: key), visible.indices.contains(from + direction) else {
            return .ignored
        }
        drop(key, on: visible[from + direction], edge: direction < 0 ? .before : .after)
        return .handled
    }
}

// Keep pointer movement local to the row so it doesn't redraw the menu bar preview.
private struct MetricRow<Content: View>: View {
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    @ViewBuilder let content: (Bool) -> Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        VStack(alignment: .leading, spacing: 7) { content(enabled && hovered) }
            .padding(.vertical, 4).padding(.horizontal, 6)
            .background {
                if enabled && hovered {
                    shape.fill(.background).shadow(color: .black.opacity(0.13), radius: 4, y: 2)
                        .overlay(shape.stroke(Color.accentColor.opacity(0.28)))
                }
            }
            .contentShape(Rectangle()).contentShape(.dragPreview, shape)
            .onHover { hovered = $0 }
    }
}
