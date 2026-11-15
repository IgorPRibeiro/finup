//
//  FloatingAddButton.swift
//  finup
//

import SwiftUI

/// The "+": a free-floating Liquid Glass button over the whole screen. Drag
/// it anywhere; on release it snaps to the nearest side edge (AssistiveTouch
/// style) and the spot is remembered. A tap opens the add menu, which unfolds
/// from the button's current position.
struct AddButtonOverlay: View {
    let menuOpen: Bool
    let toggle: () -> Void
    let pick: (AddAction) -> Void

    @AppStorage("fab.edge") private var storedEdge = FabEdge.trailing.rawValue
    @AppStorage("fab.fraction") private var storedFraction = 1.0
    /// Resets by itself if the drag is cancelled, so the button can never get stuck.
    @GestureState private var dragTranslation: CGSize?
    @State private var snapCount = 0
    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var placement: FabPlacement { FabPlacement(storedEdge: storedEdge, fraction: storedFraction) }

    var body: some View {
        GeometryReader { proxy in
            let geometry = FabGeometry(container: proxy.size)
            let placement = placement
            GlassEffectContainer(spacing: 16) {
                plusButton(geometry, placement)
                    .overlay(alignment: menuAlignment(geometry, placement)) {
                        if menuOpen { menu(geometry, placement) }
                    }
            }
            .position(position(geometry, placement))
        }
        // Like system tab bars: capped size, labels stay readable via VoiceOver.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: snapCount)
    }

    private func position(_ geometry: FabGeometry, _ placement: FabPlacement) -> CGPoint {
        let start = geometry.center(for: placement)
        guard let t = dragTranslation else { return start }
        return geometry.clamp(CGPoint(x: start.x + t.width, y: start.y + t.height))
    }

    // MARK: - Button

    private func plusButton(_ geometry: FabGeometry, _ placement: FabPlacement) -> some View {
        Image(systemName: "plus")
            .font(.title2.weight(.semibold))
            .rotationEffect(.degrees(menuOpen ? 45 : 0))
            .foregroundStyle(.black)
            .frame(width: FabGeometry.diameter, height: FabGeometry.diameter)
            .glassEffect(.regular.tint(.white).interactive(), in: .circle)
            .glassEffectID("add", in: glass)
            .contentShape(.circle)
            .onTapGesture(perform: toggle)
            .gesture(drag(geometry, placement), isEnabled: !menuOpen)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(menuOpen ? "Fechar menu de adicionar" : "Adicionar")
            .accessibilityHint("Receita, gasto, voz ou importar extrato")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, toggle)
            .accessibilityAction(named: "Mover para a esquerda") { move(.left, placement) }
            .accessibilityAction(named: "Mover para a direita") { move(.right, placement) }
            .accessibilityAction(named: "Mover para cima") { move(.up, placement) }
            .accessibilityAction(named: "Mover para baixo") { move(.down, placement) }
    }

    private func drag(_ geometry: FabGeometry, _ placement: FabPlacement) -> some Gesture {
        let start = geometry.center(for: placement)
        return DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .updating($dragTranslation) { value, state, _ in state = value.translation }
            .onEnded { value in
                let end = CGPoint(x: start.x + value.translation.width, y: start.y + value.translation.height)
                apply(geometry.snap(end))
            }
    }

    private func move(_ direction: FabDirection, _ placement: FabPlacement) {
        let target = placement.moved(direction)
        guard target != placement else {
            AccessibilityNotification.Announcement("Não dá para mover mais nessa direção").post()
            return
        }
        apply(target)
    }

    private func apply(_ target: FabPlacement) {
        let update = {
            storedEdge = target.edge.rawValue
            storedFraction = target.fraction
        }
        if reduceMotion { update() } else { withAnimation(.snappy(duration: 0.3), update) }
        snapCount += 1
    }

    // MARK: - Menu

    private func menuAlignment(_ geometry: FabGeometry, _ placement: FabPlacement) -> Alignment {
        let trailing = placement.edge == .trailing
        switch geometry.menuLayout(for: placement) {
        case .above: return trailing ? .topTrailing : .topLeading
        case .below: return trailing ? .bottomTrailing : .bottomLeading
        case .inward: return trailing ? .trailing : .leading
        }
    }

    @ViewBuilder private func menu(_ geometry: FabGeometry, _ placement: FabPlacement) -> some View {
        let trailing = placement.edge == .trailing
        // The item closest to the button is always "Importar".
        switch geometry.menuLayout(for: placement) {
        case .above:
            VStack(alignment: trailing ? .trailing : .leading, spacing: FabGeometry.menuGap) {
                ForEach(AddAction.allCases) { item($0, trailing: trailing) }
            }
            .fixedSize()
            .offset(x: trailing ? -4 : 4, y: -(FabGeometry.menuHeight + FabGeometry.menuGap))
        case .below:
            VStack(alignment: trailing ? .trailing : .leading, spacing: FabGeometry.menuGap) {
                ForEach(AddAction.allCases.reversed()) { item($0, trailing: trailing) }
            }
            .fixedSize()
            .offset(x: trailing ? -4 : 4, y: FabGeometry.menuHeight + FabGeometry.menuGap)
        case .inward:
            let actions = trailing ? AddAction.allCases : AddAction.allCases.reversed()
            HStack(spacing: FabGeometry.menuGap) {
                ForEach(Array(actions)) { stackedItem($0) }
            }
            .fixedSize()
            .offset(x: (trailing ? -1 : 1) * (FabGeometry.diameter + FabGeometry.menuGap))
        }
    }

    /// Label faces the screen center: left of the circle on the right edge, and vice versa.
    private func item(_ action: AddAction, trailing: Bool) -> some View {
        Button { pick(action) } label: {
            HStack(spacing: 12) {
                if trailing { label(action) }
                circle(action)
                if !trailing { label(action) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.accessibilityLabel)
    }

    private func stackedItem(_ action: AddAction) -> some View {
        Button { pick(action) } label: {
            VStack(spacing: 4) {
                circle(action)
                label(action)
            }
            .frame(width: 72)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.accessibilityLabel)
    }

    private func label(_ action: AddAction) -> some View {
        Text(action.title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
    }

    private func circle(_ action: AddAction) -> some View {
        Image(systemName: action.symbol)
            .font(.title3.weight(.semibold))
            .foregroundStyle(action == .income || action == .expense ? .black : .white)
            .frame(width: FabGeometry.menuItem, height: FabGeometry.menuItem)
            .glassEffect(.regular.tint(action.tint).interactive(), in: .circle)
            .glassEffectID(action, in: glass)
    }
}
