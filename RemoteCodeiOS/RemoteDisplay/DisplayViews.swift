import RemoteDisplayClient
import SwiftUI

/// Remote Display inside Remote Code, full screen: the Mac's windows and displays in Remote
/// Code's own look, opened from `DisplayLauncher`.
struct DisplayHomeView: View {
    let store: DisplayStore
    var close: () -> Void

    var body: some View {
        Group {
            switch store.phase {
            case .ready:
                DisplayRootView(model: store.model, accessory: AnyView(leadingButtons))
                    .displayStyle(DisplayStyle(
                        background: AnyView(GradientBackground()),
                        cardFill: AnyShapeStyle(.regularMaterial),
                        screenFill: AnyShapeStyle(Brand.gradient)
                    ))
            case .failed(let message):
                status {
                    DisplayStatusCard(symbol: "macwindow.badge.plus", title: "Remote Display isn't answering", message: message) {
                        Button("Try Again") { Task { await store.open() } }
                            .buttonStyle(GradientButtonStyle())
                    }
                }
            case .pairing:
                status {
                    DisplayStatusCard(symbol: "lock.rectangle.on.rectangle", title: "Pairing with Remote Display…") {
                        ProgressView().controlSize(.large)
                    }
                }
            case .idle, .opening:
                status {
                    DisplayStatusCard(symbol: "macwindow.on.rectangle", title: "Opening Remote Display on your Mac…") {
                        ProgressView().controlSize(.large)
                    }
                }
            }
        }
        .task { await store.open() }
    }

    /// The screens before the overview: the gradient, one card in the middle, and Close.
    private func status<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack {
            content()
                .padding(24)
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gradientBackground()
                .navigationTitle("Display")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { closeButton }
                }
        }
    }

    private var closeButton: some View {
        Button("Close", systemImage: "xmark", action: close)
    }

    @ViewBuilder private var leadingButtons: some View {
        HStack(spacing: 4) {
            closeButton
            if store.needsPermissions {
                Button {
                    Task { await store.requestPermissions() }
                } label: {
                    Label("Ask the Mac for Permission", systemImage: "lock.shield")
                }
            }
        }
    }
}

/// A glass card with a gradient symbol, a title, an optional message and an action.
private struct DisplayStatusCard<Action: View>: View {
    let symbol: String
    let title: LocalizedStringKey
    var message: String?
    @ViewBuilder var action: Action

    var body: some View {
        VStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Brand.gradient)
                .frame(width: 64, height: 64)
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .accessibilityHidden(true)
            Text(title)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            action.padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassCard(cornerRadius: 24)
    }
}

/// Remote Display's way in: a small gradient button floating over every tab. Drag it up, down
/// or to the other side; it settles at the nearer edge and stays there.
struct DisplayLauncher: View {
    var open: () -> Void
    @AppStorage("remoteCode.displayLauncher.trailing") private var trailing = true
    /// 0…1 of the room it can move in, top to bottom.
    @AppStorage("remoteCode.displayLauncher.y") private var y = 0.62
    @State private var drag: CGSize = .zero
    @State private var dragging = false

    private let size: CGFloat = 54
    private let margin: CGFloat = 14
    /// Kept clear at the bottom for the tab bar and the chat composer's send button.
    private let bottomClearance: CGFloat = 96

    var body: some View {
        GeometryReader { proxy in
            let room = proxy.size
            let top = size / 2 + 60
            let bottom = max(top, room.height - bottomClearance - size / 2)
            let x = trailing ? room.width - margin - size / 2 : margin + size / 2
            let restY = top + (bottom - top) * y
            button
                .position(x: x + drag.width, y: restY + drag.height)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 6)
                        .onChanged { value in
                            if !dragging { dragging = true; Haptics.tap() }
                            drag = value.translation
                        }
                        .onEnded { value in
                            let endX = x + value.predictedEndTranslation.width
                            let endY = min(bottom, max(top, restY + value.translation.height))
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                                trailing = endX > room.width / 2
                                y = bottom > top ? (endY - top) / (bottom - top) : 0
                                drag = .zero
                                dragging = false
                            }
                        }
                )
        }
        .transition(.scale.combined(with: .opacity))
    }

    private var button: some View {
        Button(action: open) {
            Image(systemName: "macwindow.on.rectangle")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Brand.gradient, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                .shadow(color: Brand.indigo.opacity(0.35), radius: dragging ? 16 : 10, y: dragging ? 8 : 4)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .scaleEffect(dragging ? 1.1 : 1)
        .animation(.snappy(duration: 0.2), value: dragging)
        .accessibilityLabel(Text("Display"))
        .accessibilityHint(Text("Shows your Mac's windows and screen."))
    }
}
