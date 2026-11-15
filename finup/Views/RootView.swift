//
//  RootView.swift
//  finup
//

import SwiftUI

/// "Finup — Dark" palette: pure black, iOS dark greys and system accents.
enum Theme {
    static let background = Color.black
    static let card = Color(hex: 0x1C1C1E)
    static let raised = Color(hex: 0x2C2C2E)
    static let separator = Color(hex: 0x38383A)
    static let muted = Color(hex: 0x3A3A3C)
    static let strong = Color(hex: 0x636366)
    static let secondary = Color(hex: 0x8E8E93)
    static let tertiary = Color(hex: 0xAEAEB2)
    static let green = Color(hex: 0x30D158)
    static let red = Color(hex: 0xFF453A)
    /// Red for text on dark cards (better contrast than `red`).
    static let redText = Color(hex: 0xFF6961)
    static let orange = Color(hex: 0xFF9F0A)
    static let blue = Color(hex: 0x0A84FF)

    /// "+R$ 1.200,00" / "−R$ 45,90" (true minus sign, as in the design).
    static func signed(_ value: Decimal) -> String {
        let text = ImportFormat.money(abs(value))
        return (value < 0 ? "−" : "+") + text
    }

    /// Compact pt_BR: "seg", "13 nov" (no trailing dots, no "de").
    static func short(_ date: Date, _ style: Date.FormatStyle) -> String {
        date.formatted(style.locale(ImportFormat.locale))
            .replacingOccurrences(of: ".", with: "")
            .replacingOccurrences(of: " de ", with: " ")
    }

    static var utcStyle: Date.FormatStyle { Date.FormatStyle(timeZone: ImportFormat.utc) }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Solid card (Liquid Glass stays on the floating controls).
struct CardModifier: ViewModifier {
    var radius: CGFloat = 24
    var padding: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: .rect(cornerRadius: radius))
    }
}

extension View {
    func card(radius: CGFloat = 24, padding: CGFloat = 20) -> some View {
        modifier(CardModifier(radius: radius, padding: padding))
    }
}

/// White capsule, the design's main call to action.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(isEnabled ? .black : Theme.secondary)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(isEnabled ? .white : Theme.raised, in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.smooth(duration: 0.15), value: configuration.isPressed)
    }
}

/// Grey capsule for secondary actions.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Theme.raised, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Side by side, or stacked at accessibility text sizes so amounts never truncate.
struct AdaptiveRow<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: spacing)) : AnyLayout(HStackLayout(spacing: spacing))
        layout { content }
    }
}

/// Text link ("Ajustar", "Ver tudo") with a 44pt hit area.
struct LinkButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
    }
}

/// Honest placeholder for features without a backend yet.
struct UnavailableNote: View {
    let text: String

    var body: some View {
        Label(text, systemImage: "info.circle")
            .font(.footnote)
            .foregroundStyle(Theme.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Root

enum Route: Hashable { case importHub, dailyLimit }

/// App shell: Início/Extrato with a floating Liquid Glass bar and the "+" menu.
struct RootView: View {
    let store: FinanceStore
    /// Starts `StatementImportCoordinator` (file picker → review → save).
    let onImport: () -> Void

    @State private var tab: Tab = .home
    @State private var path: [Route] = []
    @State private var menuOpen = false
    @State private var entry: EntrySheet?
    /// Kept here so the Extrato month and filter survive a tab switch.
    @State private var ledgerMonth: Date?
    @State private var ledgerFilter: LedgerView.Filter = .all

    enum Tab: String, CaseIterable { case home = "Início", ledger = "Extrato" }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch tab {
                case .home: HomeView(store: store, open: { path.append($0) }, showLedger: { tab = .ledger })
                case .ledger: LedgerView(store: store, selectedMonth: $ledgerMonth, filter: $ledgerFilter)
                }
            }
            .accessibilityHidden(menuOpen)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .importHub:
                    ImportHubView(store: store, onImport: onImport) {
                        path.removeAll()
                        tab = .ledger
                    }
                case .dailyLimit:
                    DailyLimitView(store: store)
                }
            }
        }
        .overlay {
            if menuOpen {
                Color.black.opacity(0.78)
                    .ignoresSafeArea()
                    .onTapGesture { setMenu(false) }
                    .accessibilityLabel("Fechar menu de adicionar")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.escape) { setMenu(false) }
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if path.isEmpty {
                FloatingBar(tab: $tab, menuOpen: menuOpen, toggleMenu: { setMenu(!menuOpen) }, pick: pick)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.25), value: path.isEmpty)
        .sheet(item: $entry) { sheet in
            switch sheet {
            case .income: ManualEntryView(kind: .income)
            case .expense: ManualEntryView(kind: .expense)
            case .voice: VoiceEntryView()
            }
        }
        .background(Theme.background)
        .tint(Theme.blue)
        .preferredColorScheme(.dark)
        .environment(\.locale, ImportFormat.locale)
    }

    private func setMenu(_ open: Bool) {
        withAnimation(.snappy(duration: 0.25)) { menuOpen = open }
    }

    private func pick(_ action: AddAction) {
        setMenu(false)
        switch action {
        case .income: entry = .income
        case .expense: entry = .expense
        case .voice: entry = .voice
        case .importStatement: path.append(.importHub)
        }
    }
}

enum EntrySheet: Identifiable {
    case income, expense, voice
    var id: Self { self }
}

enum AddAction: CaseIterable, Identifiable {
    case income, expense, voice, importStatement
    var id: Self { self }

    var title: String {
        switch self {
        case .income: "Receita"
        case .expense: "Gasto"
        case .voice: "Voz"
        case .importStatement: "Importar"
        }
    }

    var symbol: String {
        switch self {
        case .income: "plus"
        case .expense: "minus"
        case .voice: "mic.fill"
        case .importStatement: "square.and.arrow.down"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .income: "Adicionar receita"
        case .expense: "Adicionar gasto"
        case .voice: "Adicionar por voz"
        case .importStatement: "Importar extrato"
        }
    }

    var tint: Color {
        switch self {
        case .income: Theme.green
        case .expense: Theme.red
        case .voice: Theme.blue
        case .importStatement: Theme.raised
        }
    }
}

/// Tab pill + "+" button; the add menu morphs out of the same glass container.
private struct FloatingBar: View {
    @Binding var tab: RootView.Tab
    let menuOpen: Bool
    let toggleMenu: () -> Void
    let pick: (AddAction) -> Void
    @Namespace private var glass

    var body: some View {
        GlassEffectContainer(spacing: 16) {
            VStack(alignment: .trailing, spacing: 14) {
                if menuOpen {
                    ForEach(AddAction.allCases) { action in
                        Button { pick(action) } label: {
                            HStack(spacing: 12) {
                                Text(action.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Image(systemName: action.symbol)
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(action == .income || action == .expense ? .black : .white)
                                    .frame(width: 56, height: 56)
                                    .glassEffect(.regular.tint(action.tint).interactive(), in: .circle)
                                    .glassEffectID(action, in: glass)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(action.accessibilityLabel)
                    }
                }

                HStack(spacing: 12) {
                    HStack(spacing: 4) {
                        ForEach(RootView.Tab.allCases, id: \.self) { item in
                            tabButton(item)
                        }
                    }
                    .padding(6)
                    .glassEffect(.regular, in: .capsule)
                    .glassEffectID("tabs", in: glass)

                    Button(action: toggleMenu) {
                        Image(systemName: "plus")
                            .font(.title2.weight(.semibold))
                            .rotationEffect(.degrees(menuOpen ? 45 : 0))
                            .foregroundStyle(.black)
                            .frame(width: 64, height: 64)
                            .glassEffect(.regular.tint(.white).interactive(), in: .circle)
                            .glassEffectID("add", in: glass)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(menuOpen ? "Fechar menu de adicionar" : "Adicionar")
                    .accessibilityHint("Receita, gasto, voz ou importar extrato")
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        // Like system tab bars: capped size, labels stay readable via VoiceOver.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func tabButton(_ item: RootView.Tab) -> some View {
        let selected = tab == item
        return Button {
            tab = item
        } label: {
            VStack(spacing: 2) {
                Image(systemName: item == .home ? "house" : "list.bullet")
                    .font(.title3)
                Text(item.rawValue)
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(selected ? .white : Theme.secondary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(selected ? Color.white.opacity(0.14) : .clear, in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.rawValue)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}
