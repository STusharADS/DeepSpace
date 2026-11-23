//
//  DeepSpaceApp.swift
//  DeepSpace
//
//  A small control window plus a fully immersive space: you float in an asteroid
//  field near Saturn, with its rings and moons, the Milky Way and the distant Sun.
//

import RealityKit
import SwiftUI

@main
struct DeepSpaceApp: App {
    @State private var immersionStyle: ImmersionStyle = .full
    /// Shared between the window's flight pad and the Pilot in the immersive space.
    @State private var flight = FlightControls()

    init() {
        // Tumbling and drifting asteroids (see Drift.swift).
        DriftComponent.registerComponent()
        DriftSystem.registerSystem()
        RockShapeComponent.registerComponent()
        FarRockSetComponent.registerComponent()
    }

    var body: some SwiftUI.Scene {
        WindowGroup {
            ContentView()
                .environment(flight)
        }
        .defaultSize(width: 480, height: 600)
        // Keep the control window low and out of the way of the view.
        .defaultWindowPlacement { _, _ in
            WindowPlacement(.utilityPanel)
        }

        ImmersiveSpace(id: SpaceImmersiveView.spaceID) {
            SpaceImmersiveView()
                .environment(flight)
        }
        .immersionStyle(selection: $immersionStyle, in: .full)
    }
}
