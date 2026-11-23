//
//  ContentView.swift
//  DeepSpace
//

import SwiftUI

struct ContentView: View {
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Environment(FlightControls.self) private var flight
    @State private var isImmersed = false
    @State private var isBusy = false
    @State private var didAutoOpen = false
    @State private var drifting = true

    var body: some View {
        VStack(spacing: 16) {
            Text("Deep Space")
                .font(.extraLargeTitle2)

            Text(isImmersed
                 ? "Look around: Saturn is ahead, the Sun is over your right shoulder and the core of the Milky Way is up to the left."
                 : "Float in an asteroid field near Saturn, its rings and moons, under the Milky Way.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            if isImmersed {
                FlightPad(flight: flight)
                Text("Pinch and hold an arrow to fly the way you're looking. Saturn is about 350 m away: turn on Fast, which speeds up in open space and slows down near things. A game controller works too.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Asteroids drift", isOn: $drifting)
                    .frame(maxWidth: 260)
                    .onChange(of: drifting) { _, newValue in
                        DriftSystem.isPaused = !newValue
                    }
            }

            Button(isImmersed ? "Leave Space" : "Enter Space") {
                Task { await toggleImmersion() }
            }
            .disabled(isBusy)

            // Required credit for the star map (svs.gsfc.nasa.gov/4851).
            Text("Star map: NASA/Goddard Space Flight Center Scientific Visualization Studio. Gaia DR2: ESA/Gaia/DPAC.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(28)
        .task {
            // Open the space straight away so it is easy to try in the simulator.
            guard !didAutoOpen else { return }
            didAutoOpen = true
            await toggleImmersion()
        }
    }

    private func toggleImmersion() async {
        isBusy = true
        defer { isBusy = false }
        if isImmersed {
            await dismissImmersiveSpace()
            isImmersed = false
            flight.stopAll()
        } else {
            switch await openImmersiveSpace(id: SpaceImmersiveView.spaceID) {
            case .opened:
                isImmersed = true
            default:
                isImmersed = false
            }
        }
    }
}

/// Hold-to-fly arrows, straight up and down, 30° turns, a speed switch and a way back.
private struct FlightPad: View {
    @Bindable var flight: FlightControls

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button { flight.turnLeft() } label: {
                    Label("Turn left", systemImage: "arrow.counterclockwise")
                }
                .help("Turn left 30°")

                VStack(spacing: 8) {
                    HoldButton(label: "Fly forward", systemImage: "arrow.up") { flight.forward = $0 ? 1 : 0 }
                    HStack(spacing: 8) {
                        HoldButton(label: "Slide left", systemImage: "arrow.left") { flight.strafe = $0 ? -1 : 0 }
                        HoldButton(label: "Fly back", systemImage: "arrow.down") { flight.forward = $0 ? -1 : 0 }
                        HoldButton(label: "Slide right", systemImage: "arrow.right") { flight.strafe = $0 ? 1 : 0 }
                    }
                }

                VStack(spacing: 8) {
                    HoldButton(label: "Rise", systemImage: "chevron.up.2") { flight.lift = $0 ? 1 : 0 }
                    HoldButton(label: "Sink", systemImage: "chevron.down.2") { flight.lift = $0 ? -1 : 0 }
                }

                Button { flight.turnRight() } label: {
                    Label("Turn right", systemImage: "arrow.clockwise")
                }
                .help("Turn right 30°")
            }
            .labelStyle(.iconOnly)

            HStack(spacing: 16) {
                Toggle("Fast", isOn: $flight.fast)
                    .toggleStyle(.button)
                Button("Back to start", systemImage: "arrow.uturn.backward") { flight.returnToStart() }
            }
        }
    }
}

/// A round button that reports when it is pressed and released (pinch-and-hold on Vision Pro).
private struct HoldButton: View {
    let label: String
    let systemImage: String
    let onPressChange: (Bool) -> Void
    @State private var isPressed = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.title2.weight(.semibold))
            .frame(width: 54, height: 54)
            .background(isPressed ? AnyShapeStyle(.tint) : AnyShapeStyle(.regularMaterial), in: .circle)
            .contentShape(.hoverEffect, .circle)
            .hoverEffect()
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !isPressed {
                            isPressed = true
                            onPressChange(true)
                        }
                    }
                    .onEnded { _ in
                        isPressed = false
                        onPressChange(false)
                    }
            )
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                onPressChange(true)
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    onPressChange(false)
                }
            }
    }
}
