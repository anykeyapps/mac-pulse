import PulseCore
import SwiftUI
import UniformTypeIdentifiers

enum MetricDropEdge {
    case before, after

    init(y: CGFloat, height: CGFloat) {
        self = y < height / 2 ? .before : .after
    }

    init?(_ session: DropSession) {
        guard session.localSession != nil, session.itemsCount == 1 else { return nil }
        self.init(y: session.location.y, height: session.size.height)
    }

    static func resolve(
        _ edge: Self?, accepted: (Self) -> Bool
    ) -> (indicator: Self?, operation: DropOperation) {
        guard let edge else { return (nil, .forbidden) }
        return accepted(edge) ? (edge, .move) : (nil, .cancel)
    }
}

// macOS 26 supports local SwiftUI drags but has no reorderable stacks.
private struct MetricDrag: Codable, Identifiable, Transferable {
    let id: MenuMetric

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json).visibility(.ownProcess)
    }
}

struct LocalDragRows<Row: View>: View {
    let order: [MenuMetric]
    let canDrop: (MenuMetric, MenuMetric, MetricDropEdge) -> Bool
    let drop: (MenuMetric, MenuMetric, MetricDropEdge) -> Void
    @ViewBuilder let row: (MenuMetric, Binding<MenuMetric?>) -> Row
    @State private var dragging: MenuMetric?

    var body: some View {
        VStack(spacing: 0) {
            ForEach(order) { key in
                row(key, $dragging).modifier(
                    MetricDropTarget(
                        accepts: { edge in
                            guard let source = dragging else { return false }
                            return canDrop(source, key, edge)
                        },
                        move: { source, edge in
                            drop(source, key, edge)
                        }))
            }
        }
    }
}

struct MetricDragHandle: ViewModifier {
    let key: MenuMetric
    let language: Language
    let dragging: Binding<MenuMetric?>?

    func body(content: Content) -> some View {
        if let dragging {
            content.draggable(MetricDrag(id: key)) {
                Label(key.name(language), systemImage: "line.3.horizontal")
                    .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
            .dragConfiguration(
                DragConfiguration(
                    operationsWithinApp: .init(allowCopy: false, allowMove: true),
                    operationsOutsideApp: .init(allowCopy: false))
            )
            .onDragSessionUpdated { session in
                switch session.phase {
                case .initial, .active:
                    if dragging.wrappedValue != key { dragging.wrappedValue = key }
                default:
                    if dragging.wrappedValue == key { dragging.wrappedValue = nil }
                }
            }
            .onDisappear {
                if dragging.wrappedValue == key { dragging.wrappedValue = nil }
            }
        } else {
            content
        }
    }
}

struct MetricDropTarget: ViewModifier {
    let accepts: (MetricDropEdge) -> Bool
    let move: (MenuMetric, MetricDropEdge) -> Void
    @State private var edge: MetricDropEdge?

    func body(content: Content) -> some View {
        // Include the gap between rows so the insertion line is itself a drop target.
        content.padding(.vertical, 2).contentShape(Rectangle())
            .overlay(alignment: edge == .before ? .top : .bottom) {
                if let current = edge, accepts(current) {
                    Capsule().fill(.tint).frame(height: 2).allowsHitTesting(false)
                }
            }
            .dropDestination(for: MetricDrag.self) { items, session in
                guard let position = MetricDropEdge(session), let item = items.first else { return }
                move(item.id, position)
            }
            .dropConfiguration { session in
                DropConfiguration(
                    operation: MetricDropEdge.resolve(MetricDropEdge(session), accepted: accepts).operation)
            }
            .onDropSessionUpdated { session in
                switch session.phase {
                case .entering, .active:
                    let position = MetricDropEdge.resolve(MetricDropEdge(session), accepted: accepts)
                        .indicator
                    if edge != position { edge = position }
                default:
                    edge = nil
                }
            }
    }
}
