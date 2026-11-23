//
//  SpaceLayout.swift
//  DeepSpace
//
//  Where the asteroids go and how they move, plus the Sun's direction. Written by
//  space_assets/blender_scripts/build_space.py as SpaceLayout.json. Every vector is in
//  RealityKit coordinates: metres, +Y up, -Z = the way you face when the space opens.
//

import Foundation
import simd

struct SpaceLayout: Decodable {
    /// A near asteroid: a copy of one of the eight sculpted prototypes that tumbles and
    /// drifts round a small circle (spots are spaced so no two rocks can ever touch).
    struct NearRock: Decodable {
        let prototype: String
        let scale: Float
        let center: [Float]
        let wobbleA: [Float]
        let wobbleB: [Float]
        let wobbleRadius: Float
        let wobblePeriod: Float
        let wobblePhase: Float
        let spinAxis: [Float]
        let spinPeriod: Float
    }

    /// One merged mesh of distant rocks that turns slowly about an axis through the viewer.
    struct FarGroup: Decodable {
        let name: String
        let orbitAxis: [Float]
        let orbitSpeed: Float
        /// Each rock: centre relative to the group's origin (the eye) and bounding radius.
        let rocks: [[Float]]?
    }

    /// Saturn's oblate body and ring radii, for flying around it.
    struct Saturn: Decodable {
        let center: [Float]
        let pole: [Float]
        let radiusEquator: Float
        let radiusPolar: Float
        let ringInner: Float
        let ringOuter: Float
    }

    struct Moon: Decodable {
        let name: String
        let center: [Float]
        let radius: Float
    }

    /// Unit vector pointing at the Sun.
    let sunDirection: [Float]
    let eye: [Float]
    let saturnDirection: [Float]
    let near: [NearRock]
    let far: [FarGroup]
    let saturn: Saturn?
    let moons: [Moon]?

    static func load() -> SpaceLayout? {
        guard let url = Bundle.main.url(forResource: "SpaceLayout", withExtension: "json"),
              let data = try? Data(contentsOf: url) else {
            print("SpaceLayout.json is missing")
            return nil
        }
        do {
            return try JSONDecoder().decode(SpaceLayout.self, from: data)
        } catch {
            print("SpaceLayout.json: \(error)")
            return nil
        }
    }
}

extension Array where Element == Float {
    /// The first three values as a vector.
    var vector: SIMD3<Float> {
        count >= 3 ? SIMD3(self[0], self[1], self[2]) : .zero
    }
}
