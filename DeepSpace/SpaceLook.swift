//
//  SpaceLook.swift
//  DeepSpace
//
//  Gives every object in Space.usdz its look. The far objects (the star sky, Saturn,
//  its rings and moons) were painted with their lighting already worked out from where
//  you float (space_assets/make_textures.py), so they use unlit materials: cheap, and
//  exactly the colours that were painted. The asteroids move, so they're lit live by the
//  Sun with baked colour and normal maps (space_assets/blender_scripts/build_space.py).
//
//  Textures are ASTC-compressed .ktx files with mipmaps (made by install_assets.sh).
//

import Metal
import QuartzCore
import RealityKit
import UIKit

enum SpaceLook {
    static let skyFaces = ["Sky_PX", "Sky_NX", "Sky_PY", "Sky_NY", "Sky_PZ", "Sky_NZ"]
    static let moons = ["Moon_Titan", "Moon_Rhea", "Moon_Dione", "Moon_Enceladus"]
    static let rockCount = 8

    /// Applies every texture it finds and returns how many objects got their look.
    @discardableResult
    static func apply(to space: Entity) async -> Int {
        let start = CACurrentMediaTime()
        var applied = 0

        // Painted, unlit objects. Longitude wraps around Saturn and the moons.
        for name in skyFaces + ["Saturn"] + moons {
            guard let entity = space.findEntity(named: name),
                  let texture = await load(name) else { continue }
            let wrapsU = !name.hasPrefix("Sky")
            var material = UnlitMaterial(applyPostProcessToneMap: false)
            material.color = .init(tint: .white, texture: parameter(texture, s: wrapsU ? .repeat : .clampToEdge, t: .clampToEdge))
            if !wrapsU {
                material.faceCulling = .none     // the sky is seen from inside
            }
            setMaterial(material, in: entity)
            disableShadows(in: entity)
            applied += 1
        }

        // Rings: see-through, with the planet's shadow painted in. u = radius, v = angle.
        // Two faces: the sunlit north side, and the south side where sunlight filters through
        // (thin rings glow, the dense B ring goes dark). Each is visible only from its own side.
        if let opacity = await load("Rings_opacity") {
            for (name, image) in [("Rings", "Rings_color"), ("RingsUnder", "Rings_under_color")] {
                guard let ring = space.findEntity(named: name), let color = await load(image) else { continue }
                var material = UnlitMaterial(applyPostProcessToneMap: false)
                material.color = .init(tint: .white, texture: parameter(color, s: .clampToEdge, t: .repeat))
                material.blending = .transparent(opacity: .init(scale: 1.0, texture: parameter(opacity, s: .clampToEdge, t: .repeat)))
                material.faceCulling = .back
                setMaterial(material, in: ring)
                disableShadows(in: ring)
                applied += 1
            }
        }

        // Asteroids: physically based, lit by the Sun. Far belt groups share their prototype's maps.
        for index in 0..<rockCount {
            guard let color = await load("Asteroid\(index)_color"),
                  let normal = await load("Asteroid\(index)_normal") else { continue }
            var material = PhysicallyBasedMaterial()
            material.baseColor = .init(tint: .white, texture: parameter(color, s: .repeat, t: .repeat))
            material.normal = .init(texture: parameter(normal, s: .repeat, t: .repeat))
            material.roughness = .init(floatLiteral: 0.92)
            material.metallic = .init(floatLiteral: 0.0)
            material.specular = .init(floatLiteral: 0.3)
            if let prototype = space.findEntity(named: "Asteroid\(index)") {
                setMaterial(material, in: prototype)
                applied += 1
            }
            if let far = space.findEntity(named: "FarRocks\(index)") {
                setMaterial(material, in: far)
                applied += 1
            }
        }
        #if DEBUG
        print(String(format: "SpaceLook: styled %d objects in %.2f s", applied, CACurrentMediaTime() - start))
        #endif
        return applied
    }

    private static func load(_ name: String) async -> TextureResource? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "ktx") else {
            print("SpaceLook: \(name).ktx isn't in the app")
            return nil
        }
        do {
            return try await TextureResource(contentsOf: url, withName: name)
        } catch {
            print("SpaceLook: couldn't load \(name).ktx: \(error)")
            return nil
        }
    }

    /// Mipmapped, anisotropic filtering (keeps the rings sharp at a slant).
    private static func parameter(_ texture: TextureResource, s: MTLSamplerAddressMode, t: MTLSamplerAddressMode) -> MaterialParameters.Texture {
        let descriptor = MTLSamplerDescriptor()
        descriptor.sAddressMode = s
        descriptor.tAddressMode = t
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.mipFilter = .linear
        descriptor.maxAnisotropy = 8
        var parameter = MaterialParameters.Texture(texture)
        parameter.sampler = MaterialParameters.Texture.Sampler(descriptor)
        return parameter
    }

    private static func setMaterial(_ material: any RealityKit.Material, in entity: Entity) {
        if var model = entity.components[ModelComponent.self] {
            model.materials = Array(repeating: material, count: max(1, model.materials.count))
            entity.components.set(model)
        }
        for child in entity.children {
            setMaterial(material, in: child)
        }
    }

    /// Far, painted objects already include their shadows, and they must not block the
    /// Sun's shadow map for the asteroids.
    static func disableShadows(in entity: Entity) {
        if entity.components.has(ModelComponent.self) {
            entity.components.set(DynamicLightShadowComponent(castsShadow: false))
        }
        for child in entity.children {
            disableShadows(in: child)
        }
    }
}
