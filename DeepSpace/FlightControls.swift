//
//  FlightControls.swift
//  DeepSpace
//
//  Shared flying input: the window's flight pad writes here, and the Pilot (running in
//  the immersive space) reads it every frame.
//

import Foundation
import Observation

@Observable
final class FlightControls {
    /// -1 = fly back, +1 = fly forward (the way you're looking), while a button is held.
    var forward: Float = 0
    /// -1 = slide left, +1 = slide right.
    var strafe: Float = 0
    /// -1 = sink straight down, +1 = rise straight up.
    var lift: Float = 0
    /// Fly faster.
    var fast = false
    /// Turn requests in radians (positive = turn right); the Pilot consumes them.
    var pendingTurn: Float = 0
    /// Set to jump back to where you started.
    var returnToStartRequested = false

    static let snapTurn: Float = .pi / 6  // 30°

    func turnLeft() { pendingTurn -= Self.snapTurn }
    func turnRight() { pendingTurn += Self.snapTurn }
    func returnToStart() { returnToStartRequested = true }

    func stopAll() {
        forward = 0
        strafe = 0
        lift = 0
    }
}
