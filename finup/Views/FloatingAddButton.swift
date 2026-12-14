//
//  FloatingAddButton.swift
//  finup
//

import SwiftUI

/// The "+": a free-floating solid white button over the whole screen. Drag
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var placement: FabPlacement { FabPlacement(storedEdge: storedEdge, fraction: storedFraction) }

    var body: some View {
        GeometryReader { proxy in
            let geometry = FabGeometry(container: proxy.size)
            let placement = placement
            plusButton(geometry, placement)
                .background { constellation(geometry, placement) }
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
            .rotationEffect(.degrees(menuOpen && !reduceMotion ? 135 : 0))
            .animation(reduceMotion ? nil : .spring(duration: 0.4, bounce: 0.35), value: menuOpen)
            .foregroundStyle(.black)
            .frame(width: FabGeometry.diameter, height: FabGeometry.diameter)
            .background(.white, in: .circle)
            .shadow(color: .white.opacity(0.25), radius: 14)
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
        guard !menuOpen else { return }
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

    // MARK: - Menu (Constelação)

    /// Gasto, Receita, Voz, Importar: the order of `FabGeometry.bubbleOffsets`.
    private static let order: [AddAction] = [.expense, .income, .voice, .importStatement]

    private func constellation(_ geometry: FabGeometry, _ placement: FabPlacement) -> some View {
        let offsets = geometry.bubbleOffsets(for: placement)
        let visible = menuOpen
        return ZStack {
            ForEach(Array(FabGeometry.ringDiameters.enumerated()), id: \.offset) { _, d in
                Circle()
                    .strokeBorder(Theme.raised, lineWidth: 1)
                    .frame(width: d, height: d)
                    .allowsHitTesting(false)
                    .scaleEffect(visible || reduceMotion ? 1 : 0.4)
                    .opacity(visible ? 1 : 0)
                    .animation(reduceMotion ? fade : .easeOut(duration: visible ? 0.5 : 0.2), value: visible)
            }
            ForEach(Array(Self.order.enumerated()), id: \.element) { i, action in
                bubble(action, index: i, offset: offsets[i], visible: visible)
            }
        }
        .frame(width: FabGeometry.diameter, height: FabGeometry.diameter)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, toggle)
    }

    private var fade: Animation { .easeInOut(duration: 0.15) }

    private func bubble(_ action: AddAction, index: Int, offset: CGSize, visible: Bool) -> some View {
        let d = FabGeometry.bubbleDiameters[index]
        let pop: Animation = reduceMotion ? fade
            : visible ? .timingCurve(0.34, 1.56, 0.64, 1, duration: 0.5).delay(Double(index) * 0.05)
            : .easeIn(duration: 0.18)
        return Button { pick(action) } label: {
            VStack(spacing: 4) {
                floating(index: index, active: visible) {
                    Image(systemName: action.symbol)
                        .font(.system(size: d * 0.42, weight: .bold))
                        .foregroundStyle(action.iconColor)
                        .frame(width: d, height: d)
                        .background(Theme.card, in: .circle)
                        .overlay(Circle().strokeBorder(action.tint, lineWidth: 1.5))
                        .shadow(color: action.tint.opacity(0.4), radius: 12)
                }
                Text(action.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 72)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.accessibilityLabel)
        .accessibilitySortPriority(action == .income ? 4 : action == .expense ? 3 : action == .voice ? 2 : 1)
        // Popped out of the "+" centre; the label hangs below the bubble.
        .offset(x: visible || reduceMotion ? offset.width : 0, y: (visible || reduceMotion ? offset.height : 0) + 9.5)
        .scaleEffect(visible || reduceMotion ? 1 : 0.2)
        .opacity(visible ? 1 : 0)
        .animation(pop, value: visible)
    }

    /// ±5pt vertical drift, 3.2s ease-in-out, out of phase per bubble. Off when closed or Reduce Motion.
    @ViewBuilder private func floating<C: View>(index: Int, active: Bool, @ViewBuilder _ content: @escaping () -> C) -> some View {
        if active && !reduceMotion {
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate / 3.2 - Double(index) * 0.25
                content().offset(y: -2.5 * (1 - cos(2 * .pi * t)))
            }
        } else {
            content()
        }
    }
}
