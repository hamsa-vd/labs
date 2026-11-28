import Metal
import RealityKit
import UIKit

/// The dive drawn in RealityKit: an orthographic camera looking at the reef from the side,
/// so the play is still flat but everything in it is a real 3D object lit by real lights.
///
/// One world point (the units `DiveSim` uses) is one centimetre here.
@MainActor
final class DiveStage {
    static let metres: Float = 0.01

    let root = Entity()
    private let camera = Entity()
    private let backdrop: ModelEntity
    /// Sea-coloured haze between the rocks and Gulp, so the rocks sit back in the water.
    private let haze: ModelEntity
    private let reef = Entity()
    private let sun = Entity()
    private let fill = Entity()
    private let glowLight = Entity()
    private var sparkles: [ModelEntity] = []
    /// Sparkle already handed to Gulp, by index.
    private var eaten: [Bool] = []
    /// Sparkle on its way into Gulp's mouth: progress runs 0 to 1.
    private var swallowing: [(index: Int, progress: Float, from: SIMD3<Float>)] = []
    /// Seconds a sparkle takes to fly into the mouth.
    private static let swallowTime: Float = 0.14
    /// One lamp at the end of each zone.
    private var lampViews: [ModelEntity] = []
    private var gulp: GulpModel?
    /// The rock kit from `Art/rocks.usdz`, each ready to copy and fit to a reef rectangle.
    private var rockShapes: [RockShape] = []
    private enum KitState { case loading, loaded, failed }
    private var rockKit = KitState.loading
    /// Glowing fungi clusters from `Art/fungi.usdz`, each with its base at its origin.
    private var fungiShapes: [Entity] = []
    /// Goes up each time a kit finishes loading; the reef is placed again when it changes.
    private var kitVersion = 0
    private var placedVersion = -1
    private let rockLayer = Entity()
    /// Pufferfish and seahorses, rebuilt with the reef.
    private let creatureLayer = Entity()
    /// The two states of `Art/pufferfish.usdz`, each with the body's centre at its origin.
    private var pufferKit: (calm: Entity, puffed: Entity)?
    /// `Art/seahorse.usdz`: the seahorse (origin at its tail loop), its seagrass, and a deep-sea whip coral
    /// for the dark (both with their origin at the base).
    private var seahorseKit: (horse: Entity, grass: Entity, whip: Entity?)?
    /// `Art/jelly.usdz`: a moon jelly, origin at the middle of the bell's underside.
    private var jellyKit: Entity?
    /// `Art/anglerfish.usdz`: a deep-sea anglerfish facing +X, origin at the body's middle, with `lure_tip` and
    /// `pivot_jaw`, `pivot_rod`, `pivot_tail` and fin pivots.
    private var anglerKit: Entity?
    private var anglerViews: [AnglerView] = []
    private static var loggedAngler = false
    /// `Art/octopus.usdz`: an octopus facing +X in two poses, `octo_hold` (its arms round a boulder at `grip`)
    /// and `octo_hide`, with `ground` under it on its shelf.
    private var octopusKit: Entity?
    /// `Art/gulper.usdz`: a gulper eel facing +X, with `head_open` and `head_full`, `mouth`, `pouch` and a
    /// chain of tail pivots.
    private var gulperKit: Entity?
    private var octopusViews: [OctopusView] = []
    private var gulperViews: [GulperView] = []
    private static var loggedGulper = false
    private var pufferViews: [PufferView] = []
    private var seahorseViews: [SeahorseView] = []
    private var jellyViews: [JellyView] = []
    private var seedViews: [Entity] = []
    /// How far each picked-up seed's pop has got, 0 to 1.
    private var seedPops: [Float] = []
    private let seaLight = Entity()
    /// Drifting specks and sunlight shafts.
    private let ambience = SeaAmbience()
    private let plankton = PlanktonField()
    private let homes = HomeGates()
    private let sound = DiveSound()
    /// Seconds the scene has been running (not paused), for the ambience.
    private var sceneTime: Double = 0
    private var seaLightReceiver: ImageBasedLightReceiverComponent?
    private var builtDive = -1
    /// Plays by itself when launched with `-autopilot 1` or `2`.
    private let autopilot = Autopilot.fromLaunch()
    private var shownBackdrop: CGFloat = -1
    var subscription: EventSubscription?

    /// Soft light around Gulp: its glow lighting up the water.
    private let halo: ModelEntity

    // Colours. The pitch: almost black navy water, with Gulp's light-blue glowing water as the main light.
    private static let shallow = UIColor(red: 0.04, green: 0.15, blue: 0.33, alpha: 1)
    private static let deep = UIColor(red: 0.012, green: 0.03, blue: 0.07, alpha: 1)
    private static let sparkleColor = UIColor(red: 1.00, green: 0.88, blue: 0.54, alpha: 1)
    /// #5BBEFF, the top of Gulp's water.
    static let glowColor = UIColor(red: 0.36, green: 0.75, blue: 1.0, alpha: 1)
    // Every creature has its own light, so in the dark it's found by its colour.
    private static let pufferGlow = UIColor(red: 1.00, green: 0.70, blue: 0.28, alpha: 1)
    private static let seahorseGlow = UIColor(red: 0.50, green: 1.00, blue: 0.88, alpha: 1)
    private static let grassGlow = UIColor(red: 0.72, green: 1.00, blue: 0.69, alpha: 1)
    private static let whipGlow = UIColor(red: 0.37, green: 0.85, blue: 1.00, alpha: 1)
    private static let jellyGlow = UIColor(red: 0.66, green: 0.72, blue: 1.00, alpha: 1)
    /// The anglerfish's faint lateral spots, and the light that shows its body when Gulp glows.
    private static let anglerGlow = UIColor(red: 0.44, green: 0.89, blue: 0.82, alpha: 1)
    /// #FF8F7A: the octopus's sucker rims.
    private static let octopusGlow = UIColor(red: 1.00, green: 0.56, blue: 0.48, alpha: 1)
    /// #FF4F7B: the gulper eel's tail tip, its tell in the dark.
    private static let gulperGlow = UIColor(red: 1.00, green: 0.31, blue: 0.48, alpha: 1)
    /// The octopus's ink glows down here, a violet cloud, so it shows against the dark water.
    private static let inkColor = UIColor(red: 0.72, green: 0.45, blue: 1.00, alpha: 1)
    /// A faint light behind each held boulder, so the stone plugging the gap stands out from the shelf.
    private static let boulderGlow = UIColor(red: 0.62, green: 0.78, blue: 1.00, alpha: 1)
    private static let sunIntensity: Float = 2600
    private static let fillIntensity: Float = 900
    private static let seaLightExponent: Float = 0.6

    init() {
        backdrop = ModelEntity(mesh: .generatePlane(width: 200, height: 200), materials: [UnlitMaterial(color: Self.shallow)])
        backdrop.position = [0, 0, -30]
        camera.addChild(backdrop)
        haze = ModelEntity(mesh: .generatePlane(width: 200, height: 200), materials: [Self.hazeMaterial(Self.shallow, 0)])
        // The camera sits at z = 10; this puts the haze just behind Gulp (and in front of the rocks).
        haze.position = [0, 0, -10 - Self.hazeDepth]
        camera.addChild(haze)
        halo = ModelEntity(mesh: .generatePlane(width: 1, height: 1), materials: [Self.haloMaterial()])
        // Just in front of the haze: behind Gulp, over the rocks.
        halo.position = [0, 0, -Self.hazeDepth + 0.05]
        halo.components.set(OpacityComponent(opacity: 0))
        root.addChild(camera)
        root.addChild(reef)
        root.addChild(rockLayer)
        root.addChild(creatureLayer)
        root.addChild(ambience.root)
        root.addChild(plankton.root)
        root.addChild(homes.root)

        // Sunlight from above and in front, a little cyan as it is underwater, and a soft fill so the shadow side isn't black.
        sun.components.set(DirectionalLightComponent(color: UIColor(red: 0.88, green: 0.97, blue: 1, alpha: 1), intensity: Self.sunIntensity))
        sun.orientation = simd_quatf(angle: -.pi / 3, axis: [1, 0, 0]) * simd_quatf(angle: 0.35, axis: [0, 1, 0])
        root.addChild(sun)
        fill.components.set(DirectionalLightComponent(color: UIColor(red: 0.6, green: 0.75, blue: 1, alpha: 1), intensity: Self.fillIntensity))
        fill.orientation = simd_quatf(angle: .pi / 5, axis: [1, 0, 0])
        root.addChild(fill)
    }

    /// Loads Gulp, then starts loading the rocks and sea light in the background. Call once, before the
    /// first frame. The dive can start as soon as Gulp is in: the first rocks are below the starting view.
    /// Called once, when Gulp and every kit are in. Loading a kit stalls the main thread for a moment, so the
    /// dive stays covered until then rather than stutter as it starts.
    var onReady: (() -> Void)?
    private var gulpIn = false
    private var reefIn = false
    private var reported = false

    // MARK: Kit cache

    /// Every model, kept once loaded. Loading one holds the main thread for a few hundred milliseconds, so the
    /// first dive loads them and later dives copy these instead, which is almost instant. A copy shares the
    /// meshes and textures, and each stage works on its own copy, so these originals stay as loaded.
    private static var kitCache: [String: Entity] = [:]
    private static var seaLightCache: EnvironmentResource?
    private static var memoryWatch: NSObjectProtocol?

    /// A fresh copy of the kit called `name`, from the cache, or loaded into it the first time.
    private static func kit(named name: String) async throws -> Entity {
        watchMemory()
        if let cached = kitCache[name] { return cached.clone(recursive: true) }
        let loaded = try await Entity(named: name)
        kitCache[name] = loaded
        return loaded.clone(recursive: true)
    }

    /// Lets the kits go if the system runs short of memory; the next dive loads them again.
    private static func watchMemory() {
        guard memoryWatch == nil else { return }
        memoryWatch = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                             object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                kitCache.removeAll()
                seaLightCache = nil
            }
        }
    }

    /// How far loading has got, 0 to 1, as each model comes in: for the loading bar.
    var onProgress: ((Double) -> Void)?
    /// Gulp, the sea light, the rocks, the fungi and six creatures.
    private static let loadSteps = 10
    private var stepsDone = 0

    private func stepDone() {
        stepsDone += 1
        onProgress?(min(1, Double(stepsDone) / Double(Self.loadSteps)))
    }

        private func reportIfReady() {
        guard gulpIn, reefIn, !reported else { return }
        reported = true
        onReady?()
    }

    func load() async {
        guard gulp == nil else { return }
        Task { await loadReef() }
        do {
            let model = try await Self.kit(named: "gulp")
            let gulp = GulpModel(model: model, shellWidth: 0)
            self.gulp = gulp
            glowLight.components.set(PointLightComponent(color: Self.glowColor, intensity: 0, attenuationRadius: 3))
            gulp.root.addChild(glowLight)
            gulp.root.addChild(halo)
            root.addChild(gulp.root)
        } catch {
            print("[Deepglow] Couldn't load gulp.usdz: \(error)")
        }
        gulpIn = true
        stepDone()
        reportIfReady()
    }

    private func loadReef() async {
        await addSeaLight()
        stepDone()
        do {
            loadRocks(try await Self.kit(named: "rocks"))
            rockKit = .loaded
        } catch {
            print("[Deepglow] Couldn't load rocks.usdz: \(error)")
            rockKit = .failed
        }
        kitVersion += 1
        stepDone()
        do {
            loadFungi(try await Self.kit(named: "fungi"))
            kitVersion += 1
        } catch {
            print("[Deepglow] Couldn't load fungi.usdz: \(error)")
        }
        stepDone()
        do {
            let kit = try await Self.kit(named: "pufferfish")
            if let calm = Self.part(named: "puffer_calm", in: kit), let puffed = Self.part(named: "puffer_puffed", in: kit) {
                pufferKit = (calm, puffed)
                kitVersion += 1
                print("[Deepglow] Pufferfish kit loaded")
            }
        } catch {
            print("[Deepglow] Couldn't load pufferfish.usdz: \(error)")
        }
        stepDone()
        do {
            let kit = try await Self.kit(named: "seahorse")
            if let horse = Self.part(named: "seahorse", in: kit), let grass = Self.part(named: "seagrass", in: kit) {
                seahorseKit = (horse, grass, Self.part(named: "seawhip", in: kit))
                kitVersion += 1
                print("[Deepglow] Seahorse kit loaded, sea whip: \(seahorseKit?.whip != nil)")
            }
        } catch {
            print("[Deepglow] Couldn't load seahorse.usdz: \(error)")
        }
        stepDone()
        do {
            let kit = try await Self.kit(named: "jelly")
            if let jelly = Self.part(named: "jelly", in: kit) {
                jellyKit = jelly
                kitVersion += 1
                print("[Deepglow] Jelly kit loaded")
            }
        } catch {
            print("[Deepglow] Couldn't load jelly.usdz: \(error)")
        }
        stepDone()
        do {
            let kit = try await Self.kit(named: "octopus")
            if let octopus = Self.part(named: "octopus", in: kit) {
                octopusKit = octopus
                kitVersion += 1
                print("[Deepglow] Octopus kit loaded")
            }
        } catch {
            print("[Deepglow] Couldn't load octopus.usdz: \(error)")
        }
        stepDone()
        do {
            let kit = try await Self.kit(named: "gulper")
            if let gulper = Self.part(named: "gulper", in: kit) {
                gulperKit = gulper
                kitVersion += 1
                print("[Deepglow] Gulper eel kit loaded")
            }
        } catch {
            print("[Deepglow] Couldn't load gulper.usdz: \(error)")
        }
        stepDone()
        do {
            let kit = try await Self.kit(named: "anglerfish")
            if let angler = Self.part(named: "angler", in: kit) {
                anglerKit = angler
                kitVersion += 1
                let tip = angler.findEntity(named: "lure_tip")?.position(relativeTo: angler)
                print("[Deepglow] Anglerfish kit loaded, lure tip at \(tip.map { "\($0)" } ?? "missing")")
            }
        } catch {
            print("[Deepglow] Couldn't load anglerfish.usdz: \(error)")
        }
        stepDone()
        reefIn = true
        reportIfReady()
    }

    /// The object called `name` in a kit, wrapped so its own origin (not where it sat in the kit) is at
    /// the wrapper's origin, and Y is up.
    static func part(named name: String, in kit: Entity) -> Entity? {
        // The deepest group with that name: a kit's top group can share a part's name (`seahorse.usdz`'s
        // `/seahorse` holds `seahorse`, `seagrass` and `seawhip`), and so can a single mesh inside the part,
        // which is skipped.
        func deepest(_ e: Entity) -> Entity? {
            for child in e.children {
                if let inner = deepest(child) { return inner }
            }
            let bareMesh = e.components.has(ModelComponent.self) && e.children.isEmpty
            return e.name == name && !bareMesh ? e : nil
        }
        guard let found = deepest(kit) else {
            print("[Deepglow] \(kit.name) has no \(name)")
            return nil
        }
        let copy = found.clone(recursive: true)
        var matrix = found.transformMatrix(relativeTo: kit)
        matrix.columns.3 = [0, 0, 0, 1]
        copy.transform = Transform(matrix: matrix)
        let holder = Entity()
        holder.name = name
        holder.addChild(copy)
        return holder
    }

    // MARK: Frame

    /// Sound on or off, from the tuning sheet.
    var soundEnabled: Bool {
        get { sound.isEnabled }
        set { sound.isEnabled = newValue }
    }

    /// Stops the sound while the app is in the background, and starts it again.
    func pauseSound() { sound.pause() }
    func resumeSound() { sound.resume() }

    func frame(sim: DiveSim, dt: Double) {
        if let autopilot, !sim.isPaused {
            autopilot.frame(sim)
        } else {
            sim.step(dt)
        }
        guard sim.unit > 0 else { return }
        sound.update(sim: sim, dt: dt)
        let m = Self.metres
        if builtDive != sim.diveID {
            build(sim)
        } else if placedVersion != kitVersion {
            placeRocks(sim)
        }

        // Camera: centred on the screen. The orthographic scale is half the screen height.
        let centre = sim.cameraCenter
        camera.position = [Float(centre.x) * m, Float(centre.y) * m, 10]
        if var ortho = camera.components[OrthographicCameraComponent.self] {
            let scale = Float(sim.viewSize.height) * m / 2
            if ortho.scale != scale {
                ortho.scale = scale
                camera.components.set(ortho)
            }
        }

        // The sea darkens and the sunlight fades through the zones: a short sunlit reef, the twilight's blue
        // dusk, then black, where Gulp and the creatures are the only light.
        let daylight = Float(sim.daylight)
        let darkness = 1 - daylight
        if abs(CGFloat(darkness) - shownBackdrop) > 0.004 {
            shownBackdrop = CGFloat(darkness)
            let sea = Self.mix(Self.shallow, Self.deep, CGFloat(darkness))
            backdrop.model?.materials = [UnlitMaterial(color: sea)]
            haze.model?.materials = [Self.hazeMaterial(sea, darkness)]
            Self.setIntensity(Self.sunIntensity * daylight, on: sun)
            Self.setIntensity(Self.fillIntensity * (0.12 + 0.88 * daylight), on: fill)
            if var ibl = seaLight.components[ImageBasedLightComponent.self] {
                ibl.intensityExponent = Self.seaLightExponent + log2(max(daylight, 0.03))
                seaLight.components.set(ibl)
            }
        }
        sceneTime += dt
        ambience.update(centre: [Float(centre.x) * m, Float(centre.y) * m],
                        size: [Float(sim.viewSize.width) * m, Float(sim.viewSize.height) * m],
                        progress: darkness, time: sceneTime, dt: Float(dt))
        homes.build(sim, metres: m, halo: { Self.haloMaterial($0) })
        homes.update(sim, dt: dt, metres: m, centre: centre, viewSize: sim.viewSize)
        plankton.build(sim, metres: m)
        plankton.update(sim, metres: m, centre: [Float(centre.x) * m, Float(centre.y) * m],
                        viewSize: [Float(sim.viewSize.width) * m, Float(sim.viewSize.height) * m], darkness: darkness)

        // Sparkle: a gentle twinkle; once collected it's sucked into Gulp's mouth, then gone.
        for (i, dot) in sparkles.enumerated() where i < sim.collected.count {
            if sim.collected[i], !eaten[i] {
                eaten[i] = true
                swallowing.append((index: i, progress: 0, from: dot.position))
            }
            if !sim.collected[i] {
                let twinkle = 0.85 + 0.25 * Float(sin(sim.clock * 3 + Double(i) * 1.7))
                dot.scale = SIMD3(repeating: twinkle)
            }
        }
        swallow(dt: Float(min(dt, 1.0 / 30)))
        updateCreatures(sim, dt: Float(min(dt, 1.0 / 30)))
        updateDeepCreatures(sim, dt: Float(min(dt, 1.0 / 30)))
        // Lamps breathe while asleep and swell when woken.
        for (i, lamp) in lampViews.enumerated() where i < sim.lampsWoken.count {
            if sim.lampsWoken[i] {
                lamp.scale = SIMD3(repeating: min(1.3, lamp.scale.x + Float(dt) * 0.8))
            } else {
                lamp.scale = SIMD3(repeating: 1 + 0.07 * sin(Float(sim.clock) * 2 + Float(i)))
            }
        }

        // Gulp, and the light it gives off: a flash when it glows.
        if let gulp {
            // Inside a gulper eel, Gulp is a small shape seen through the stretched pouch.
            let inside = sim.swallowed != nil
            // Just behind the eel's middle, so the pouch's skin is in front of it.
            gulp.root.position = [Float(sim.gulp.x) * m, Float(sim.gulp.y) * m, inside ? -0.32 : 0]
            gulp.root.scale = SIMD3(repeating: inside ? 0.55 : 1)
            let steer = sim.steer.map { SIMD2<Float>(Float($0.dx), Float($0.dy)) }
            var flash: Float = 0
            for effect in sim.effects {
                let age = Float((sim.clock - effect.start) / effect.duration)
                switch effect.kind {
                case .glow: flash = max(flash, 1 - age)
                case .bump where age < 0.05: gulp.bump()
                default: break
                }
            }
            let light = Float(sim.light)
            gulp.update(velocity: [Float(sim.velocity.dx), Float(sim.velocity.dy)], steer: steer,
                        fill: light, glow: flash, darkness: darkness, clock: sim.clock, dt: Float(min(dt, 1.0 / 30)))
            if var point = glowLight.components[PointLightComponent.self] {
                point.intensity = (3000 + 50000 * darkness) * light + 90000 * flash
                point.attenuationRadius = Float(sim.reachRadius) * m * 2.2
                glowLight.components.set(point)
            }
            // The halo: faint in daylight, strong in the dark, and flaring out to the reach ring on a glow.
            let reach = Float(sim.reachRadius) * m
            let size = reach * 2 * (0.55 + 0.35 * light + 0.45 * flash)
            halo.scale = [size, size, 1]
            let opacity = min(1, light * (0.10 + 0.55 * darkness) + 0.55 * flash)
            halo.components.set(OpacityComponent(opacity: opacity))
        }
    }

    /// Moves eaten sparkle into the mouth, shrinking, and gulps when each arrives.
    private func swallow(dt: Float) {
        guard !swallowing.isEmpty else { return }
        let mouth = gulp?.mouthPosition
        for k in swallowing.indices {
            swallowing[k].progress += dt / Self.swallowTime
            let item = swallowing[k]
            let dot = sparkles[item.index]
            let t = min(1, item.progress)
            if let mouth {
                dot.position = item.from + (mouth - item.from) * (t * t)
            }
            dot.scale = SIMD3(repeating: 1 - 0.7 * t)
            if item.progress >= 1 {
                dot.isEnabled = false
                gulp?.eat()
            }
        }
        swallowing.removeAll { $0.progress >= 1 }
    }

    // MARK: Building the reef

    private func build(_ sim: DiveSim) {
        builtDive = sim.diveID
        let m = Self.metres
        if camera.components[OrthographicCameraComponent.self] == nil {
            var ortho = OrthographicCameraComponent()
            ortho.near = 0.1
            ortho.far = 60
            ortho.scaleDirection = .vertical
            ortho.scale = Float(sim.viewSize.height) * m / 2
            camera.components.set(ortho)
        }
        reef.children.removeAll()
        sparkles = []
        eaten = Array(repeating: false, count: sim.course.sparkles.count)
        swallowing = []
        placeRocks(sim)

        var sparkleMaterial = UnlitMaterial(color: Self.sparkleColor)
        sparkleMaterial.blending = .transparent(opacity: 0.95)
        let dotMesh = MeshResource.generateSphere(radius: 5 * m)
        // Each sparkle glows softly, so it reads as light (fuel), not as the drifting specks of marine snow.
        let glowMesh = MeshResource.generatePlane(width: 34 * m, height: 34 * m)
        let glowMaterial = Self.haloMaterial(Self.sparkleColor)
        for point in sim.course.sparkles {
            let dot = ModelEntity(mesh: dotMesh, materials: [sparkleMaterial])
            dot.position = [Float(point.x) * m, Float(point.y) * m, 0]
            let glow = ModelEntity(mesh: glowMesh, materials: [glowMaterial])
            glow.position.z = -0.05
            glow.components.set(OpacityComponent(opacity: 0.6))
            dot.addChild(glow)
            reef.addChild(dot)
            sparkles.append(dot)
        }

        // Glowseeds: a turning gold gem in a warm glow, bigger and steadier than sparkle.
        seedViews = []
        seedPops = Array(repeating: 0, count: sim.course.seeds.count)
        let gemMesh = MeshResource.generateBox(size: 11 * m)
        let gemMaterial = UnlitMaterial(color: UIColor(red: 1, green: 0.79, blue: 0.30, alpha: 1))
        let seedGlowMesh = MeshResource.generatePlane(width: 70 * m, height: 70 * m)
        let seedGlowMaterial = Self.haloMaterial(UIColor(red: 1, green: 0.79, blue: 0.30, alpha: 1))
        for point in sim.course.seeds {
            let seed = Entity()
            seed.position = [Float(point.x) * m, Float(point.y) * m, 0]
            let gem = ModelEntity(mesh: gemMesh, materials: [gemMaterial])
            gem.orientation = Self.gemTilt
            seed.addChild(gem)
            let glow = ModelEntity(mesh: seedGlowMesh, materials: [seedGlowMaterial])
            glow.position.z = -0.1
            glow.components.set(OpacityComponent(opacity: 0.8))
            seed.addChild(glow)
            reef.addChild(seed)
            seedViews.append(seed)
        }

        // A lamp at the end of each zone: a warm pearl with a wide glow, a beacon in the dark below.
        let pearl = MeshResource.generateSphere(radius: Float(sim.lampRadius) * 0.32 * m)
        let beaconMesh = MeshResource.generatePlane(width: Float(sim.lampRadius) * 5 * m, height: Float(sim.lampRadius) * 5 * m)
        let beaconMaterial = Self.haloMaterial(Self.sparkleColor)
        lampViews = sim.course.lamps.map { point in
            let lamp = ModelEntity(mesh: pearl, materials: [UnlitMaterial(color: Self.sparkleColor)])
            lamp.position = [Float(point.x) * m, Float(point.y) * m, 0]
            lamp.components.set(PointLightComponent(color: Self.sparkleColor, intensity: 40000,
                                                    attenuationRadius: Float(sim.lampRadius) * 4 * m))
            let beacon = ModelEntity(mesh: beaconMesh, materials: [beaconMaterial])
            beacon.position.z = -0.1
            beacon.components.set(OpacityComponent(opacity: 0.55))
            lamp.addChild(beacon)
            reef.addChild(lamp)
            return lamp
        }

        // The model needs the screen width to size itself, so it's sized on the first build.
        if let gulp {
            gulp.resize(shellWidth: Float(sim.radius * 2.2) * m)
        }
    }

    // MARK: Rocks

    /// One rock from the kit, wrapped so it is Y-up and its box is known.
    private struct RockShape {
        enum Kind { case boulder, slab, shelf }
        let kind: Kind
        let entity: Entity
        let bounds: BoundingBox
    }

    /// Puts a rock on every reef rectangle: nothing while the kit is still loading, plain boxes if it failed.
    private func placeRocks(_ sim: DiveSim) {
        placedVersion = kitVersion
        placeCreatures(sim)
        rockLayer.children.removeAll()
        guard rockKit != .loading else { return }
        for (i, rect) in sim.course.rocks.enumerated() {
            let rock = rock(for: rect, index: i, sim: sim)
            rockLayer.addChild(rock)
            fungi(on: rock, rect: rect, index: i, sim: sim).forEach { rockLayer.addChild($0) }
        }
    }

    // MARK: Creatures

    private struct PufferView {
        let root: Entity
        let calm: Entity
        let puffed: Entity
        let calmScale: Float
        let puffedScale: Float
        /// Each state's moving fins, with how they sit at rest.
        let fins: [(pivot: Entity, rest: simd_quatf, tail: Bool)]
        /// Its own glowing spots, and the soft light they cast in the water.
        let lights: [Entity]
        let halo: ModelEntity
        var yaw: Float = 0
    }

    private struct JellyView {
        let root: Entity
        /// The model, squashed and stretched as the bell pulses.
        let body: Entity
        let scale: Float
        let arms: [(pivot: Entity, rest: simd_quatf)]
        let lights: [Entity]
        let halo: ModelEntity
    }

    private struct AnglerView {
        let root: Entity
        let jaw: (pivot: Entity, rest: simd_quatf)?
        let rod: (pivot: Entity, rest: simd_quatf)?
        let fins: [(pivot: Entity, rest: simd_quatf, tail: Bool)]
        /// Where the lure is in the model, to put the sparkle-like light on.
        let tip: Entity?
        /// The lure's light, drawn just like sparkle, and its glow.
        let lure: ModelEntity
        let lureGlow: ModelEntity
        /// The faint spots down its sides.
        let lights: [Entity]
        /// Soft light behind the body that shows its shape when Gulp glows, or after it bites.
        let halo: ModelEntity
        var revealed: Float = 0
    }

    private struct OctopusView {
        let root: Entity
        let body: Entity
        let scale: Float
        /// The two poses; without the kit, there's just the stand-in body.
        let hold: Entity?
        let hide: Entity?
        let boulder: Entity
        let boulderHalo: ModelEntity
        let lights: [Entity]
        let halo: ModelEntity
        /// Puffs of ink, hidden until it squirts.
        let ink: [ModelEntity]
    }

    private struct GulperView {
        /// At the mouth: the eel turns round its mouth to aim its spit.
        let root: Entity
        let yaw: simd_quatf
        let open: Entity?
        let full: Entity?
        let tail: [(pivot: Entity, rest: simd_quatf)]
        let tip: Entity?
        let tipGlow: ModelEntity
        let lights: [Entity]
        let halo: ModelEntity
    }

    private struct SeahorseView {
        let horse: Entity
        let horseScale: Float
        let blades: [(pivot: Entity, rest: simd_quatf)]
        let fin: (pivot: Entity, rest: simd_quatf)?
        let glow: ModelEntity
        let lights: [Entity]
        var yaw: Float = 0
        var held: Float = 0
    }

    private func placeCreatures(_ sim: DiveSim) {
        creatureLayer.children.removeAll()
        pufferViews = []
        seahorseViews = []
        jellyViews = []
        anglerViews = []
        octopusViews = []
        gulperViews = []
        let m = Self.metres

        for point in sim.course.puffers {
            let root = Entity()
            root.position = [Float(point.x) * m, Float(point.y) * m, -0.2]
            let calm: Entity, puffed: Entity, calmScale: Float, puffedScale: Float
            if let kit = pufferKit {
                calm = kit.calm.clone(recursive: true)
                puffed = kit.puffed.clone(recursive: true)
                // The calm body is a little longer than its collision circle; the puffed ball, spines and all, fills it.
                calmScale = Float(sim.pufferRadius(0)) * 2.3 * m / max(calm.visualBounds(relativeTo: calm).extents.x, 0.001)
                puffedScale = Float(sim.pufferRadius(1)) * 2.15 * m / max(puffed.visualBounds(relativeTo: puffed).extents.x, 0.001)
            } else {
                calm = ModelEntity(mesh: .generateSphere(radius: 1), materials: [Self.plain(0.95, 0.77, 0.42)])
                puffed = ModelEntity(mesh: .generateSphere(radius: 1), materials: [Self.plain(0.95, 0.77, 0.42)])
                calmScale = Float(sim.pufferRadius(0)) * m
                puffedScale = Float(sim.pufferRadius(1)) * m
            }
            root.addChild(calm)
            root.addChild(puffed)
            let lights = Self.dress(root, glow: Self.pufferGlow, skinOpacity: 0.55)
            let halo = Self.creatureHalo(Self.pufferGlow, size: Float(sim.pufferRadius(1)) * 4.5 * m)
            root.addChild(halo)
            if let receiver = seaLightReceiver { Self.setOnModels(receiver, in: root) }
            var fins: [(Entity, simd_quatf, Bool)] = []
            for state in [calm, puffed] {
                for name in ["pivot_tail", "pivot_fin_L", "pivot_fin_R"] {
                    if let pivot = state.findEntity(named: name) { fins.append((pivot, pivot.orientation, name == "pivot_tail")) }
                }
            }
            creatureLayer.addChild(root)
            pufferViews.append(PufferView(root: root, calm: calm, puffed: puffed, calmScale: calmScale,
                                          puffedScale: puffedScale, fins: fins, lights: lights, halo: halo))
        }

        for horse in sim.course.seahorses {
            let sink: Float = 0.04
            let height = Float(horse.pole.y - horse.base.y) * m
            // Its plant from the rock top: seagrass where there's still daylight, a glowing sea whip in the dark.
            let grass: Entity
            var plantLights: [Entity] = []
            if let kit = seahorseKit {
                let deep = horse.zone == .midnight && kit.whip != nil
                grass = (deep ? kit.whip! : kit.grass).clone(recursive: true)
                plantLights = Self.dress(grass, glow: deep ? Self.whipGlow : Self.grassGlow, skinOpacity: 0.8)
                if let grip = grass.findEntity(named: "grip") {
                    // Scaled evenly, as it grows, so its grip point lands on the seahorse's tail.
                    let at = grip.position(relativeTo: grass)
                    let scale = (height + sink) / max(at.y, 0.001)
                    grass.scale = SIMD3(repeating: scale)
                    grass.position = [-at.x * scale, 0, -at.z * scale]
                } else {
                    // Tall eelgrass: stretched up to the seahorse, but kept slender (about Gulp's width).
                    let extents = grass.visualBounds(relativeTo: grass).extents
                    let wide = Float(sim.radius) * 2 * m / max(extents.x, 0.001)
                    grass.scale = [wide, height * 1.15 / max(extents.y, 0.001), wide]
                }
            } else {
                grass = ModelEntity(mesh: .generateBox(width: 0.06, height: height * 1.15, depth: 0.06),
                                    materials: [Self.plain(0.67, 0.98, 0.91)])
                grass.position.y = height * 0.575
            }
            let grassRoot = Entity()
            grassRoot.position = [Float(horse.base.x) * m, Float(horse.base.y) * m - sink, -0.4]
            grassRoot.addChild(grass)

            // The seahorse a little taller than Gulp, its tail loop on the pole.
            let model: Entity, scale: Float
            if let kit = seahorseKit {
                model = kit.horse.clone(recursive: true)
                scale = Float(sim.radius) * 2.8 * m / max(model.visualBounds(relativeTo: model).extents.y, 0.001)
            } else {
                model = ModelEntity(mesh: .generateBox(width: 0.3, height: 0.8, depth: 0.2, cornerRadius: 0.1),
                                    materials: [Self.plain(1, 0.62, 0.42)])
                scale = 1
            }
            model.scale = SIMD3(repeating: scale)
            model.position = [Float(horse.pole.x) * m, Float(horse.pole.y) * m, -0.3]
            let lights = Self.dress(model, glow: Self.seahorseGlow, skinOpacity: 0.6) + plantLights
            // Its own soft mint light, much brighter while it's holding tight.
            let glow = ModelEntity(mesh: .generatePlane(width: 1, height: 1), materials: [Self.haloMaterial(Self.seahorseGlow)])
            let glowSize = Float(sim.grabRadius) * 1.6 * m
            glow.scale = [glowSize, glowSize, 1]
            glow.position = [Float(horse.pole.x) * m, Float(horse.pole.y) * m, -0.42]
            glow.components.set(OpacityComponent(opacity: 0))

            for entity in [grassRoot, model] {
                if let receiver = seaLightReceiver { Self.setOnModels(receiver, in: entity) }
                creatureLayer.addChild(entity)
            }
            creatureLayer.addChild(glow)
            let blades = Self.entities(in: grass) { $0.name.hasPrefix("pivot_blade_") || $0.name.hasPrefix("pivot_whip_") }
                .map { ($0, $0.orientation) }
            seahorseViews.append(SeahorseView(horse: model, horseScale: scale, blades: blades,
                                              fin: model.findEntity(named: "pivot_fin").map { ($0, $0.orientation) },
                                              glow: glow, lights: lights))
        }

        for point in sim.course.jellies {
            let root = Entity()
            root.position = [Float(point.x) * m, Float(point.y) * m, -0.25]
            let body: Entity, scale: Float
            if let kit = jellyKit {
                body = kit.clone(recursive: true)
                let bell = Self.entities(in: body) { $0.name.hasPrefix("jelly_bell") }.first ?? body
                scale = Float(sim.jellyRadius) * 2.3 * m / max(bell.visualBounds(relativeTo: body).extents.x, 0.001)
            } else {
                var glass = PhysicallyBasedMaterial()
                glass.baseColor = .init(tint: Self.jellyGlow)
                glass.blending = .transparent(opacity: 0.35)
                glass.emissiveColor = .init(color: Self.jellyGlow)
                glass.emissiveIntensity = 0.4
                body = ModelEntity(mesh: .generateSphere(radius: 1), materials: [glass])
                scale = Float(sim.jellyRadius) * m
            }
            body.scale = SIMD3(repeating: scale)
            // The bell's underside is the model's origin: drop it a little so the bell sits on the collision circle.
            body.position.y = -Float(sim.jellyRadius) * 0.35 * m
            root.addChild(body)
            let lights = Self.dress(body, glow: Self.jellyGlow, skinOpacity: 0.4)
            let halo = Self.creatureHalo(Self.jellyGlow, size: Float(sim.jellyRadius) * 5 * m)
            root.addChild(halo)
            if let receiver = seaLightReceiver { Self.setOnModels(receiver, in: root) }
            creatureLayer.addChild(root)
            let arms = Self.entities(in: body) { $0.name.hasPrefix("pivot_arm_") || $0.name == "pivot_fringe" }
                .map { ($0, $0.orientation) }
            jellyViews.append(JellyView(root: root, body: body, scale: scale, arms: arms, lights: lights, halo: halo))
        }

        var lureMaterial = UnlitMaterial(color: Self.sparkleColor)
        lureMaterial.blending = .transparent(opacity: 0.95)
        for angler in sim.anglers {
            let root = Entity()
            root.position = [Float(angler.body.x) * m, Float(angler.body.y) * m, -0.3]
            // Facing left is a half turn about the vertical.
            root.orientation = simd_quatf(angle: angler.facing > 0 ? 0 : .pi, axis: [0, 1, 0])
            let model: Entity
            if let kit = anglerKit {
                model = kit.clone(recursive: true)
            } else {
                model = ModelEntity(mesh: .generateSphere(radius: Float(sim.anglerRadius) * m),
                                    materials: [Self.plain(0.08, 0.06, 0.09)])
            }
            root.addChild(model)
            creatureLayer.addChild(root)
            // Sized so its lure tip lands on the sim's lure, measured once it's in the scene.
            if anglerKit != nil, let tip = model.findEntity(named: "lure_tip") {
                let along = abs(tip.position(relativeTo: root).x)
                model.scale = SIMD3(repeating: Float(sim.unit * DiveSim.lureOffset.dx) * m / max(along, 0.001))
                // Then moved so the tip lands exactly on the lure the sim bites with.
                let tipNow = tip.position(relativeTo: root)
                let want = SIMD3<Float>(Float(sim.unit * DiveSim.lureOffset.dx) * m, Float(sim.unit * DiveSim.lureOffset.dy) * m, tipNow.z)
                model.position += want - tipNow
                if !Self.loggedAngler {
                    Self.loggedAngler = true
                    print("[Deepglow] Anglerfish lure tip in its root at \(tip.position(relativeTo: root)), scale \(model.scale.x)")
                    let b = model.visualBounds(relativeTo: root), u = Float(sim.unit) * m
                    print("[Deepglow] Anglerfish bounds in widths: x \(b.min.x / u)...\(b.max.x / u), y \(b.min.y / u)...\(b.max.y / u)")
                    for part in ["mouth", "pivot_jaw", "pivot_tail", "pivot_fin_L"] {
                        if let e = model.findEntity(named: part) { print("[Deepglow]   \(part) at \(e.position(relativeTo: root) / u)") }
                    }
                    for e in Self.entities(in: model, where: { $0.components[ModelComponent.self] != nil }) {
                        let kinds = e.components[ModelComponent.self]!.materials.map { String(describing: type(of: $0)) }
                        print("[Deepglow]   \(e.name) parent=\(e.parent?.name ?? "-") role=\(Self.role(of: e) ?? "none") \(kinds)")
                    }
                }
            }
            // Its own lure is replaced by a light drawn exactly like sparkle, so the lure can fool you.
            for esca in Self.entities(in: model, where: { $0.name.contains("esca") }) { esca.isEnabled = false }
            let lights = Self.dress(model, glow: Self.anglerGlow, skinOpacity: 0.5).filter { !$0.name.contains("esca") }
            // Black skin in black water: nearly invisible until something lights it. No sea light either:
            // only Gulp's own light shapes it, as it comes close.
            Self.setSelfLight(in: model, roles: ["_solid", "_inner"], intensity: 0.03, shade: 0.4)
            Self.setSelfLight(in: model, roles: ["_skin"], intensity: 0.07)

            let halo = Self.creatureHalo(Self.anglerGlow, size: Float(sim.anglerRadius) * 6 * m)
            halo.position = [Float(angler.body.x) * m, Float(angler.body.y) * m, -0.45]
            creatureLayer.addChild(halo)

            let lure = ModelEntity(mesh: .generateSphere(radius: 5 * m), materials: [lureMaterial])
            lure.position = [Float(angler.lure.x) * m, Float(angler.lure.y) * m, 0]
            let lureGlow = ModelEntity(mesh: .generatePlane(width: 34 * m, height: 34 * m),
                                       materials: [Self.haloMaterial(Self.sparkleColor)])
            lureGlow.position.z = -0.05
            lureGlow.components.set(OpacityComponent(opacity: 0.6))
            lure.addChild(lureGlow)
            creatureLayer.addChild(lure)

            func pivot(_ name: String) -> (Entity, simd_quatf)? {
                model.findEntity(named: name).map { ($0, $0.orientation) }
            }
            var fins: [(Entity, simd_quatf, Bool)] = []
            for name in ["pivot_tail", "pivot_fin_L", "pivot_fin_R"] {
                if let p = pivot(name) { fins.append((p.0, p.1, name == "pivot_tail")) }
            }
            anglerViews.append(AnglerView(root: root, jaw: pivot("pivot_jaw"), rod: pivot("pivot_rod"), fins: fins,
                                          tip: model.findEntity(named: "lure_tip"), lure: lure, lureGlow: lureGlow,
                                          lights: lights, halo: halo))
        }
        placeDeepCreatures(sim)
    }

    /// Octopuses on their shelves, each with its boulder, and gulper eels with their mouths open.
    private func placeDeepCreatures(_ sim: DiveSim) {
        let m = Self.metres
        let w = Float(sim.unit) * m
        for (i, octopus) in sim.octopi.enumerated() {
            let root = Entity()
            root.position = [Float(octopus.body.x) * m, Float(octopus.body.y) * m, -0.25]
            root.orientation = simd_quatf(angle: octopus.facing > 0 ? 0 : .pi, axis: [0, 1, 0])
            let body: Entity, scale: Float
            var hold: Entity?, hide: Entity?
            if let kit = octopusKit {
                body = kit.clone(recursive: true)
                hold = body.findEntity(named: "octo_hold")
                hide = body.findEntity(named: "octo_hide")
                // Sized so its grip lands on the boulder's middle, and sat on its shelf.
                let grip = body.findEntity(named: "grip").map { Self.offset(of: $0, in: body) } ?? [0.24, 0.09, 0]
                let ground = body.findEntity(named: "ground").map { Self.offset(of: $0, in: body) } ?? [0, -0.07, 0]
                scale = Float(Course.boulderOffset.dx) * w / max(grip.x - ground.x, 0.001)
                body.position = -ground * scale
            } else {
                body = ModelEntity(mesh: .generateSphere(radius: 1), materials: [Self.plain(0.85, 0.36, 0.28)])
                scale = 0.07 * w
                body.position = [0, 0.07 * w, 0]
            }
            body.scale = SIMD3(repeating: scale)
            root.addChild(body)
            hide?.isEnabled = false
            let lights = Self.dress(body, glow: Self.octopusGlow, skinOpacity: 0.6)
            let halo = Self.creatureHalo(Self.octopusGlow, size: 0.55 * w)
            halo.position = [0, 0.07 * w, -0.12]
            root.addChild(halo)
            if let receiver = seaLightReceiver { Self.setOnModels(receiver, in: root) }
            creatureLayer.addChild(root)

            let boulder = makeBoulder(index: i, sim: sim)
            creatureLayer.addChild(boulder)
            let boulderHalo = Self.creatureHalo(Self.boulderGlow, size: Float(sim.boulderRadius) * m * 4.2)
            boulderHalo.position.z = -0.05
            boulder.addChild(boulderHalo)
            var ink: [ModelEntity] = []
            for _ in 0..<7 {
                let puff = ModelEntity(mesh: .generatePlane(width: 1, height: 1), materials: [Self.haloMaterial(Self.inkColor)])
                puff.isEnabled = false
                creatureLayer.addChild(puff)
                ink.append(puff)
            }
            octopusViews.append(OctopusView(root: root, body: body, scale: scale, hold: hold, hide: hide, boulder: boulder,
                                            boulderHalo: boulderHalo, lights: lights, halo: halo, ink: ink))
        }

        for gulper in sim.gulpers {
            let root = Entity()
            root.position = [Float(gulper.mouth.x) * m, Float(gulper.mouth.y) * m, -0.3]
            let yaw = simd_quatf(angle: gulper.facing > 0 ? 0 : .pi, axis: [0, 1, 0])
            root.orientation = yaw
            let body: Entity
            var open: Entity?, full: Entity?
            if let kit = gulperKit {
                body = kit.clone(recursive: true)
                open = body.findEntity(named: "head_open")
                full = body.findEntity(named: "head_full")
                // Sized so the open mouth takes Gulp easily, and placed with the mouth on the sim's.
                let gape = (open ?? body).visualBounds(relativeTo: body).extents.y
                let scale = Float(sim.radius) * 2.6 * m / max(gape, 0.001)
                body.scale = SIMD3(repeating: scale)
                let mouth = body.findEntity(named: "mouth").map { Self.offset(of: $0, in: body) } ?? .zero
                body.position = -mouth * scale
                if !Self.loggedGulper, let pouch = body.findEntity(named: "pouch") {
                    Self.loggedGulper = true
                    let at = (Self.offset(of: pouch, in: body) - mouth) * scale / w
                    print("[Deepglow] Gulper pouch from the mouth, in widths: \(at.x), \(at.y); scale \(scale)")
                }
            } else {
                body = ModelEntity(mesh: .generateSphere(radius: Float(sim.gulpRadius) * 0.7 * m), materials: [Self.plain(0.16, 0.08, 0.2)])
            }
            root.addChild(body)
            full?.isEnabled = false
            let lights = Self.dress(body, glow: Self.gulperGlow, skinOpacity: 0.45)
            // Black in black water, like the anglerfish: only its tail tip and Gulp's light show it.
            Self.setSelfLight(in: body, roles: ["_solid", "_inner"], intensity: 0.04, shade: 0.5)
            Self.setSelfLight(in: body, roles: ["_skin"], intensity: 0.06)
            let halo = Self.creatureHalo(Self.gulperGlow, size: Float(sim.gulpRadius) * 4 * m)
            halo.position.z = -0.1
            root.addChild(halo)
            let tipGlow = ModelEntity(mesh: .generatePlane(width: 0.3 * w, height: 0.3 * w), materials: [Self.haloMaterial(Self.gulperGlow)])
            creatureLayer.addChild(tipGlow)
            creatureLayer.addChild(root)
            let tail = Self.entities(in: body) { $0.name.hasPrefix("pivot_tail_") }
                .sorted { $0.name < $1.name }
                .map { ($0, $0.orientation) }
            gulperViews.append(GulperView(root: root, yaw: yaw, open: open, full: full, tail: tail,
                                          tip: body.findEntity(named: "tail_tip"), tipGlow: tipGlow, lights: lights, halo: halo))
        }
    }

    /// An octopus's boulder: a stone from the rock kit, as round as the circle Gulp collides with.
    private func makeBoulder(index: Int, sim: DiveSim) -> Entity {
        let m = Self.metres
        let size = Float(sim.boulderRadius) * 2 * m
        let holder = Entity()
        let boulders = rockShapes.filter { $0.kind == .boulder }
        if !boulders.isEmpty {
            let rock = boulders[(index + sim.reefID) % boulders.count].entity.clone(recursive: true)
            // The scans' boxes are bigger than the stone, so it's sized from its vertices.
            let b = Self.solidBounds(of: rock)
            let s = size * 1.05 / max(max(b.extents.x, b.extents.y), 0.001)
            // Thin front to back, so it sits in front of the haze with the creatures and Gulp's light shows it.
            rock.scale = [s, s, min(s, 0.4 / max(b.extents.z, 0.001))]
            rock.position = -b.center * s
            if let receiver = seaLightReceiver { Self.setOnModels(receiver, in: rock) }
            Self.setCustom([Float(sim.course.top(of: .twilight)) * m * 1.3, 0, 0, 0], in: rock)
            holder.addChild(rock)
        } else {
            holder.addChild(ModelEntity(mesh: .generateSphere(radius: size / 2), materials: [Self.plain(0.4, 0.38, 0.36)]))
        }
        return holder
    }

    /// The stone's own extent. The scans carry stray points well outside the rock, which stretch
    /// `visualBounds` (a rock would come out a fifth shorter than asked), so this trims the outermost 0.5%
    /// of vertices on each axis.
    static func solidBounds(of entity: Entity) -> BoundingBox {
        var xs: [Float] = [], ys: [Float] = [], zs: [Float] = []
        func visit(_ e: Entity) {
            if let model = e.components[ModelComponent.self] {
                let toRoot = e.transformMatrix(relativeTo: entity)
                let contents = model.mesh.contents
                for instance in contents.instances {
                    guard let mesh = contents.models[instance.model] else { continue }
                    let m = toRoot * instance.transform
                    for part in mesh.parts {
                        for p in part.positions {
                            let w = m * SIMD4<Float>(p, 1)
                            xs.append(w.x); ys.append(w.y); zs.append(w.z)
                        }
                    }
                }
            }
            e.children.forEach(visit)
        }
        visit(entity)
        guard xs.count > 20 else { return entity.visualBounds(relativeTo: entity) }
        func range(_ v: inout [Float]) -> (Float, Float) {
            v.sort()
            let cut = v.count / 200
            return (v[cut], v[v.count - 1 - cut])
        }
        let x = range(&xs), y = range(&ys), z = range(&zs)
        return BoundingBox(min: [x.0, y.0, z.0], max: [x.1, y.1, z.1])
    }

    private func updateDeepCreatures(_ sim: DiveSim, dt: Float) {
        let m = Self.metres
        let w = Float(sim.unit) * m
        let t = Float(sim.clock)
        for (i, octopus) in sim.octopi.enumerated() where i < octopusViews.count {
            let view = octopusViews[i]
            let since = octopus.releasedAt.map { Float(sim.clock - $0) } ?? -1
            let hidden = since >= 0.12
            if let hide = view.hide {
                view.hold?.isEnabled = !hidden
                hide.isEnabled = hidden
                view.body.scale = SIMD3(repeating: view.scale * (hidden ? 1 : 1 + 0.025 * sin(t * 1.8 + Float(i))))
            } else {
                view.body.scale = SIMD3(repeating: view.scale * (hidden ? 0.6 : 1 + 0.04 * sin(t * 1.8 + Float(i))))
            }
            // A startled jump back from the boulder, then still in its crack.
            let back = hidden ? -Float(octopus.facing) * 0.04 * w * min(1, since / 0.3) : 0
            view.root.position = [Float(octopus.body.x) * m + back, Float(octopus.body.y) * m, -0.25]
            Self.breathe(view.lights, level: hidden ? 0.2 : 0.75, t: t, phase: Float(i) + 8)
            view.halo.components.set(OpacityComponent(opacity: hidden ? 0.04 : 0.3))

            // The boulder, turning as it rolls.
            let r = Float(sim.boulderRadius) * m
            view.boulder.position = [Float(octopus.boulder.x) * m, Float(octopus.boulder.y) * m, -0.25]
            let rolled = Float(octopus.boulder.x - octopus.boulderHome.x) * m + 0.3 * Float(octopus.boulder.y - octopus.boulderHome.y) * m
            view.boulder.orientation = simd_quatf(angle: -rolled / max(r, 0.001), axis: [0, 0, 1])
            view.boulderHalo.components.set(OpacityComponent(opacity: hidden ? 0.1 : 0.32 + 0.06 * sin(t * 2.2 + Float(i))))

            // Ink: a glowing cloud billowing back from where it sat, fading as it spreads.
            let inkTime: Float = 1.8
            let showing = since >= 0 && since < inkTime
            for (k, puff) in view.ink.enumerated() {
                puff.isEnabled = showing
                guard showing else { continue }
                let age = since / inkTime
                let spread = Float(k) / Float(max(1, view.ink.count - 1)) - 0.5
                let dir = SIMD2<Float>(-Float(octopus.facing) * (0.6 + 0.4 * abs(spread)), 0.4 + spread * 1.2)
                let reach = (0.04 + 0.28 * sqrt(age)) * w
                puff.position = [Float(octopus.centre.x) * m + dir.x * reach, Float(octopus.centre.y) * m + dir.y * reach, -0.15 + Float(k) * 0.01]
                let size = (0.14 + 0.36 * age) * w * (0.8 + 0.4 * abs(spread))
                puff.scale = [size, size, 1]
                puff.components.set(OpacityComponent(opacity: 0.85 * pow(1 - age, 1.2)))
            }
        }

        for (i, gulper) in sim.gulpers.enumerated() where i < gulperViews.count {
            let view = gulperViews[i]
            let inside = sim.swallowed == i
            if view.full != nil {
                view.open?.isEnabled = !inside
                view.full?.isEnabled = inside
            }
            // It turns round its mouth to aim, as it swallows, and back after it spits.
            let turn = Float(DiveSim.turn(of: gulper, at: sim.clock))
            view.root.orientation = view.yaw * simd_quatf(angle: turn, axis: [0, 0, 1])
            // A long, slow ripple down the tail.
            for (k, joint) in view.tail.enumerated() {
                let angle = 0.16 * sin(t * 1.3 - Float(k) * 0.8 + Float(i))
                joint.pivot.orientation = joint.rest * simd_quatf(angle: angle, axis: [0, 1, 0])
            }
            let resting = sim.clock < gulper.restUntil
            Self.breathe(view.lights, level: resting ? 0.4 : 0.95, t: t, phase: Float(i) + 10)
            view.halo.components.set(OpacityComponent(opacity: resting ? 0.02 : 0.07 + 0.03 * sin(t * 1.7)))
            if let tip = view.tip {
                var at = tip.position(relativeTo: creatureLayer)
                at.z = -0.35
                view.tipGlow.position = at
            }
            view.tipGlow.components.set(OpacityComponent(opacity: (resting ? 0.35 : 0.75) * (0.8 + 0.2 * sin(t * 2.3))))
            view.tipGlow.isEnabled = view.tip != nil
        }
    }

    /// Where `entity` sits in `ancestor`'s space, from its own chain of transforms. Unlike
    /// `position(relativeTo:)`, this works on a model that isn't in the scene yet.
    private static func offset(of entity: Entity, in ancestor: Entity) -> SIMD3<Float> {
        var p = SIMD4<Float>(0, 0, 0, 1)
        var current: Entity? = entity
        while let e = current, e !== ancestor {
            p = e.transform.matrix * p
            current = e.parent
        }
        return [p.x, p.y, p.z]
    }

    /// Sets how much a creature's parts with these roles light themselves, after `dress`.
    private static func setSelfLight(in creature: Entity, roles: Set<String>, intensity: Float, shade: CGFloat = 1) {
        for e in entities(in: creature, where: { $0.components[ModelComponent.self] != nil }) {
            guard let role = role(of: e), roles.contains(role), var model = e.components[ModelComponent.self] else { continue }
            model.materials = model.materials.map { material in
                guard var pbr = material as? PhysicallyBasedMaterial else { return material }
                pbr.emissiveIntensity = intensity
                if shade < 1 { pbr.baseColor.tint = UIColor(white: shade, alpha: 1) }
                return pbr
            }
            e.components.set(model)
        }
    }

    /// Every entity under `root` (itself included) that `match` picks.
    private static func entities(in root: Entity, where match: (Entity) -> Bool) -> [Entity] {
        var found: [Entity] = []
        func visit(_ e: Entity) {
            if match(e) { found.append(e) }
            e.children.forEach(visit)
        }
        visit(root)
        return found
    }

    /// A creature's soft light in the water, behind it.
    private static func creatureHalo(_ color: UIColor, size: Float) -> ModelEntity {
        let halo = ModelEntity(mesh: .generatePlane(width: size, height: size), materials: [haloMaterial(color)])
        halo.position.z = -0.12
        halo.components.set(OpacityComponent(opacity: 0))
        return halo
    }

    /// The role a part was exported with, from the end of its name (or its parent's, as a mesh can sit
    /// under a group named for the Blender object).
    private static func role(of e: Entity) -> String? {
        for name in [e.name, e.parent?.name ?? ""] {
            for role in ["_lights", "_skin", "_inner", "_eye", "_solid"] where name.lowercased().hasSuffix(role) {
                return role
            }
        }
        return nil
    }

    /// Finishes a creature exported with role suffixes: `_skin` is see-through and faintly lit from within by
    /// the creature's own colour, so it reads in black water; `_lights` glow in `glow` (the returned parts,
    /// so they can breathe); `_inner`, `_eye` and `_solid` keep their own materials, a little self-lit.
    /// A model exported without suffixes is left as it is.
    private static func dress(_ creature: Entity, glow: UIColor, skinOpacity: Float) -> [Entity] {
        var lights: [Entity] = []
        func visit(_ e: Entity) {
            if var model = e.components[ModelComponent.self], let role = role(of: e) {
                switch role {
                case "_lights":
                    model.materials = Array(repeating: UnlitMaterial(color: glow), count: max(1, model.materials.count))
                    lights.append(e)
                default:
                    model.materials = model.materials.map { material in
                        guard var pbr = material as? PhysicallyBasedMaterial else { return material }
                        if role == "_skin" {
                            pbr.blending = .transparent(opacity: .init(floatLiteral: skinOpacity))
                            pbr.faceCulling = .none
                        }
                        if role != "_eye" {
                            pbr.emissiveColor = .init(color: glow, texture: pbr.baseColor.texture)
                            pbr.emissiveIntensity = role == "_skin" ? 0.32 : 0.24
                        }
                        return pbr
                    }
                }
                e.components.set(model)
            }
            e.children.forEach(visit)
        }
        visit(creature)
        return lights
    }

    /// Lights breathe slowly; `level` is how bright the creature is right now, 0 to 1.
    private static func breathe(_ lights: [Entity], level: Float, t: Float, phase: Float) {
        let opacity = level * (0.7 + 0.3 * sin(t * 1.7 + phase))
        for light in lights { light.components.set(OpacityComponent(opacity: max(0.05, opacity))) }
    }

    private func updateCreatures(_ sim: DiveSim, dt: Float) {
        let m = Self.metres
        let t = Float(sim.clock)
        let turn = min(1, dt * 4)

        for (i, puffer) in sim.puffers.enumerated() where i < pufferViews.count {
            var view = pufferViews[i]
            view.root.position = [Float(puffer.position.x) * m, Float(puffer.position.y) * m, -0.2]
            let p = Float(puffer.puff)
            // A wobble when Gulp bounces off.
            var wobble: Float = 1
            for effect in sim.effects {
                guard case .bounce = effect.kind, effect.position.distance(to: puffer.position) < 1 else { continue }
                let age = Float((sim.clock - effect.start) / effect.duration)
                wobble = 1 + 0.14 * sin(age * .pi * 3) * (1 - age)
            }
            view.calm.isEnabled = p < 0.5
            view.puffed.isEnabled = p >= 0.5
            // A startled puffer lights up.
            Self.breathe(view.lights, level: 0.55 + 0.45 * p, t: t, phase: Float(i))
            view.halo.components.set(OpacityComponent(opacity: 0.38 + 0.45 * p))
            view.calm.scale = SIMD3(repeating: view.calmScale * (1 + 0.6 * p) * wobble)
            view.puffed.scale = SIMD3(repeating: view.puffedScale * (0.7 + 0.3 * p) * wobble)
            // Turns to keep an eye on Gulp.
            let target: Float = sim.gulp.x < puffer.position.x ? .pi : 0
            view.yaw += (target - view.yaw) * turn
            view.root.orientation = simd_quatf(angle: view.yaw, axis: [0, 1, 0])
            // Fins and tail paddle, slower when puffed.
            let beat = t * (1 - 0.6 * p) * 9 + Float(i)
            for fin in view.fins {
                let angle = fin.tail ? 0.35 * sin(beat) : 0.5 * sin(beat * 1.3)
                // Blender's Z is up inside the model: a tail wags about it, a pectoral fin flaps about X.
                fin.pivot.orientation = fin.rest * simd_quatf(angle: angle, axis: fin.tail ? [0, 0, 1] : [1, 0, 0])
            }
            pufferViews[i] = view
        }

        for (i, horse) in sim.seahorses.enumerated() where i < seahorseViews.count {
            var view = seahorseViews[i]
            let target: Float = sim.clock < horse.heldUntil ? 1 : 0
            view.held += (target - view.held) * min(1, dt * 6)
            view.glow.components.set(OpacityComponent(opacity: 0.28 + 0.45 * view.held))
            Self.breathe(view.lights, level: 0.6 + 0.4 * view.held, t: t, phase: Float(i) + 2)
            // Seagrass sways in the swell, held still while the seahorse grips it.
            let sway = 1 - 0.8 * view.held
            for (k, blade) in view.blades.enumerated() {
                let angle = 0.07 * sway * sin(t * 1.1 + Float(k) * 0.9)
                // Blender's Y is depth: turning about it leans a blade across the screen.
                blade.pivot.orientation = blade.rest * simd_quatf(angle: angle, axis: [0, 1, 0])
            }
            // The seahorse rocks with its blade, faces Gulp, and fans its little fin.
            let swinging = sim.swing?.index == i
            let facing: Float = sim.gulp.x < horse.pole.x ? .pi : 0
            view.yaw += (facing - view.yaw) * turn
            let rock = 0.06 * sway * sin(t * 1.1)
            view.horse.orientation = simd_quatf(angle: rock, axis: [0, 0, 1]) * simd_quatf(angle: view.yaw, axis: [0, 1, 0])
            let squeeze: Float = swinging ? 0.92 : 1
            view.horse.scale = SIMD3(repeating: view.horseScale * squeeze)
            if let fin = view.fin {
                fin.pivot.orientation = fin.rest * simd_quatf(angle: 0.45 * sin(t * (swinging ? 22 : 12)), axis: [0, 0, 1])
            }
            seahorseViews[i] = view
        }

        // Jellies pulse their bells and trail their arms. A jelly glows while it has light to give, and goes
        // dim for a while after giving it.
        for (i, jelly) in sim.jellies.enumerated() where i < jellyViews.count {
            let view = jellyViews[i]
            view.root.position = [Float(jelly.position.x) * m, Float(jelly.position.y) * m, -0.25]
            var squash = sin(t * 3.4 + Float(i) * 1.3)
            for effect in sim.effects {
                guard case .jelly = effect.kind, effect.position.distance(to: jelly.position) < 40 else { continue }
                let age = Float((sim.clock - effect.start) / effect.duration)
                squash += 1.6 * sin(age * .pi * 3) * (1 - age)
            }
            view.body.scale = view.scale * SIMD3(1 + 0.06 * squash, 1 - 0.1 * squash, 1 + 0.06 * squash)
            for (k, arm) in view.arms.enumerated() {
                let angle = 0.18 * sin(t * 1.7 + Float(k) * 1.1)
                arm.pivot.orientation = arm.rest * simd_quatf(angle: angle, axis: [1, 0, 0])
            }
            let charge = Float(jelly.charge)
            Self.breathe(view.lights, level: 0.15 + 0.85 * charge, t: t, phase: Float(i) + 4)
            view.halo.components.set(OpacityComponent(opacity: 0.1 + 0.55 * charge * charge))
        }

        // Anglerfish: still and patient. The lure twinkles just like sparkle and sways a little on its stalk.
        // The jaw twitches when Gulp comes close, and snaps open on a bite.
        for (i, angler) in sim.anglers.enumerated() where i < anglerViews.count {
            var view = anglerViews[i]
            let lit = sim.clock >= angler.darkUntil
            let sinceBite = Float(sim.clock - angler.bitAt)
            var open: Float = 0
            if sinceBite < 0.9 {
                open = sinceBite < 0.1 ? sinceBite / 0.1 : max(0, 1 - (sinceBite - 0.1) / 0.8)
            } else if lit {
                let near = Float(sim.gulp.distance(to: angler.lure) / (sim.unit * 0.45))
                if near < 1 { open = (0.08 + 0.06 * sin(t * 7 + Float(i))) * (1 - near) }
            }
            if let jaw = view.jaw {
                jaw.pivot.orientation = jaw.rest * simd_quatf(angle: open * 0.87, axis: [0, 1, 0])
            }
            // A lunge on the bite.
            let lunge = Float(angler.facing) * (sinceBite < 0.9 ? open : 0) * Float(sim.unit) * 0.05 * m
            view.root.position = [Float(angler.body.x) * m + lunge, Float(angler.body.y) * m, -0.3]
            if let rod = view.rod {
                rod.pivot.orientation = rod.rest * simd_quatf(angle: 0.05 * sin(t * 1.3 + Float(i)), axis: [0, 1, 0])
            }
            for (k, fin) in view.fins.enumerated() {
                let angle = fin.tail ? 0.12 * sin(t * 2.2 + Float(i)) : 0.25 * sin(t * 3 + Float(k))
                fin.pivot.orientation = fin.rest * simd_quatf(angle: angle, axis: fin.tail ? [0, 0, 1] : [1, 0, 0])
            }
            // The lure: on the stalk's tip, twinkling like sparkle; dark for a while after a bite.
            var at = view.tip?.position(relativeTo: creatureLayer) ?? [Float(angler.lure.x) * m, Float(angler.lure.y) * m, 0]
            at.z = 0
            view.lure.position = at
            let twinkle = 0.85 + 0.25 * sin(Float(sim.clock) * 3 + Float(i) * 2.3)
            view.lure.scale = SIMD3(repeating: lit ? twinkle : 0.6)
            view.lure.components.set(OpacityComponent(opacity: lit ? 1 : 0.12))
            // Shown by a glow, and while it bites.
            let target: Float = sim.clock < angler.revealedUntil ? 1 : 0
            view.revealed += (target - view.revealed) * min(1, dt * 5)
            view.halo.components.set(OpacityComponent(opacity: 0.05 + 0.5 * view.revealed))
            Self.breathe(view.lights, level: 0.25 + 0.75 * view.revealed, t: t, phase: Float(i) + 6)
            anglerViews[i] = view
        }

        // Glowseeds turn slowly and pulse; one picked up pops and is gone.
        for (i, seed) in seedViews.enumerated() where i < sim.seedsTaken.count {
            if sim.seedsTaken[i] {
                guard seed.isEnabled else { continue }
                seedPops[i] = min(1, seedPops[i] + dt / 0.25)
                seed.scale = SIMD3(repeating: 1 + 1.2 * seedPops[i])
                seed.components.set(OpacityComponent(opacity: 1 - seedPops[i]))
                if seedPops[i] >= 1 { seed.isEnabled = false }
            } else {
                // Only the gem turns; its glow stays facing the camera.
                seed.children.first?.orientation = simd_quatf(angle: t * 1.4 + Float(i), axis: [0, 1, 0])
                    * Self.gemTilt
                seed.scale = SIMD3(repeating: 1 + 0.12 * sin(t * 3 + Float(i)))
            }
        }
    }

    /// A cube stood on its corner, so it reads as a gem.
    private static let gemTilt = simd_quatf(angle: .pi / 4, axis: [0, 0, 1]) * simd_quatf(angle: .pi / 4, axis: [1, 0, 0])

    private static func plain(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: UIColor(red: r, green: g, blue: b, alpha: 1))
        material.roughness = 0.5
        return material
    }

    // MARK: Fungi

    private func loadFungi(_ kit: Entity) {
        var shapes: [Entity] = []
        func visit(_ e: Entity) {
            guard e.name.hasPrefix("fungi_") else {
                e.children.forEach(visit)
                return
            }
            let cluster = e.clone(recursive: true)
            cluster.transform = Transform(matrix: e.transformMatrix(relativeTo: kit))
            Self.useShader(Self.fungusShader, in: cluster)
            let holder = Entity()
            holder.name = e.name
            holder.addChild(cluster)
            // Put the bottom centre of the cluster (where it grows from) at the holder's origin.
            let bounds = holder.visualBounds(relativeTo: holder)
            cluster.position -= [bounds.center.x, bounds.min.y, bounds.center.z]
            shapes.append(holder)
        }
        visit(kit)
        fungiShapes = shapes.sorted { $0.name < $1.name }
        print("[Deepglow] Fungi kit: \(fungiShapes.map(\.name).joined(separator: ", "))")
    }

    /// One to three clusters on top of a rock, and sometimes one on a side that faces open water.
    /// They sit on the actual scanned pieces (not the rock's box, whose top floats above dips in the stone),
    /// only on the part that's on screen, and differently every dive.
    private func fungi(on rock: Entity, rect: CGRect, index: Int, sim: DiveSim) -> [Entity] {
        guard !fungiShapes.isEmpty else { return [] }
        let m = Self.metres
        var random = SeededRandom(seed: UInt64(index * 7919 + sim.reefID * 104729 + 1))
        // Each scanned piece's box in the world, keeping pieces whose middle is on screen.
        let screen = (Float(8) * m)...(Float(sim.viewSize.width - 8) * m)
        let pieces = Self.modelPieces(in: rock).filter { screen.contains($0.bounds.center.x) && $0.bounds.extents.x > 0.05 }
        guard !pieces.isEmpty else { return [] }
        // About a third of a rock's height tall, so small rocks get small clusters.
        let height = Float(min(rect.height, 90)) * m * 0.42
        // How far a cluster's base sinks into the stone, so its crust hides the join.
        let sink = height * 0.08
        let z = -Self.hazeDepth + 0.03
        var placed: [Entity] = []

        // `room` is how wide the stone is where the cluster grows, so its crust doesn't overhang a small rock.
        func add(at point: SIMD2<Float>, angle: Float, room: Float) {
            let shape = fungiShapes[random.int(fungiShapes.count)]
            let cluster = shape.clone(recursive: true)
            let natural = shape.visualBounds(relativeTo: shape).extents
            let scale = min(height / max(natural.y, 0.001), room * 0.75 / max(natural.x, 0.001))
                * random.float(0.7, 1.15)
            cluster.scale = SIMD3(repeating: scale)
            cluster.orientation = simd_quatf(angle: angle + random.float(-0.25, 0.25), axis: [0, 0, 1])
                * simd_quatf(angle: random.float(-0.6, 0.6), axis: [0, 1, 0])
            cluster.position = [point.x, point.y, z]
            if let receiver = seaLightReceiver { Self.setOnModels(receiver, in: cluster) }
            Self.setCustom([Float(sim.course.top(of: .midnight)) * m, random.float(0, 6.28), 0, 0], in: cluster)
            placed.append(cluster)
        }

        // On top: near the middle of a piece, on the stone's real top there.
        let topCount = rect.width > 150 ? 1 + random.int(3) : random.int(3)
        for _ in 0..<topCount {
            let piece = pieces[random.int(pieces.count)]
            let b = piece.bounds
            let x = b.center.x + b.extents.x * random.float(-0.2, 0.2)
            let top = Self.surface(of: piece.entity, at: x, side: 0, band: b.extents.x * 0.06)
                ?? [x, b.max.y - b.extents.y * 0.12]
            add(at: [top.x, top.y - sink], angle: 0, room: b.extents.x)
        }
        // A side facing open water: the outermost piece's outer face, away from the screen edge.
        let openLeft = rect.minX > 4, openRight = rect.maxX < sim.viewSize.width - 4
        if random.int(3) == 0, openLeft || openRight,
           let outer = openLeft ? pieces.min(by: { $0.bounds.min.x < $1.bounds.min.x })
                                : pieces.max(by: { $0.bounds.max.x < $1.bounds.max.x }) {
            let b = outer.bounds
            let y = b.center.y + b.extents.y * random.float(-0.15, 0.2)
            let side = openLeft ? -1 : 1
            let edge = Self.surface(of: outer.entity, at: y, side: side, band: b.extents.y * 0.06)
                ?? [openLeft ? b.min.x + b.extents.x * 0.08 : b.max.x - b.extents.x * 0.08, y]
            add(at: [edge.x - Float(side) * sink, edge.y], angle: openLeft ? .pi / 2 : -.pi / 2, room: b.extents.y)
        }
        return placed
    }

    /// Every mesh in `entity`, with its box in the world.
    private static func modelPieces(in entity: Entity) -> [(entity: Entity, bounds: BoundingBox)] {
        var pieces: [(entity: Entity, bounds: BoundingBox)] = []
        func visit(_ e: Entity) {
            if e.components.has(ModelComponent.self) {
                pieces.append((e, e.visualBounds(recursive: false, relativeTo: nil)))
            }
            e.children.forEach(visit)
        }
        visit(entity)
        return pieces
    }

    /// A point on a piece's real surface in the world, seen from the front, found from its vertices. With
    /// `side` 0 it's the highest vertex within `band` of the vertical line x = `line`; with -1 or 1, the
    /// leftmost or rightmost vertex within `band` of the horizontal line y = `line`. A turned scan's box is
    /// bigger than the stone, so this keeps clusters touching rock. Nil if the mesh can't be read.
    private static func surface(of piece: Entity, at line: Float, side: Int, band: Float) -> SIMD2<Float>? {
        guard let mesh = piece.components[ModelComponent.self]?.mesh else { return nil }
        let world = piece.transformMatrix(relativeTo: nil)
        var best: SIMD2<Float>?
        for instance in mesh.contents.instances {
            guard let model = mesh.contents.models[instance.model] else { continue }
            let transform = world * instance.transform
            for part in model.parts {
                for p in part.positions {
                    let w = transform * SIMD4(p, 1)
                    guard abs((side == 0 ? w.x : w.y) - line) <= band else { continue }
                    let point = SIMD2(w.x, w.y)
                    guard let current = best else { best = point; continue }
                    switch side {
                    case 0: if point.y > current.y { best = point }
                    case -1: if point.x < current.x { best = point }
                    default: if point.x > current.x { best = point }
                    }
                }
            }
        }
        return best
    }

    /// Wraps each formation in the kit (named `rock_boulder_a`, `rock_slab_b`, …). A formation is a group of
    /// scanned rocks that keep their own textures.
    private func loadRocks(_ kit: Entity) {
        var shapes: [RockShape] = []
        func visit(_ e: Entity) {
            let kind: RockShape.Kind? = !e.name.hasPrefix("rock_") ? nil
                : e.name.contains("boulder") ? .boulder : e.name.contains("slab") ? .slab
                : e.name.contains("shelf") ? .shelf : nil
            guard let kind else {
                e.children.forEach(visit)
                return
            }
            let formation = e.clone(recursive: true)
            formation.transform = Transform(matrix: e.transformMatrix(relativeTo: kit))
            Self.useShader(Self.scanShader, in: formation)
            let holder = Entity()
            holder.name = e.name
            holder.addChild(formation)
            shapes.append(RockShape(kind: kind, entity: holder, bounds: holder.visualBounds(relativeTo: holder)))
        }
        visit(kit)
        rockShapes = shapes.sorted { $0.entity.name < $1.entity.name }
        print("[Deepglow] Rock kit: \(rockShapes.map(\.entity.name).joined(separator: ", "))")
    }

    /// A rock from the kit stretched over `rect`, the rounded rectangle Gulp collides with.
    private func rock(for rect: CGRect, index: Int, sim: DiveSim) -> Entity {
        let m = Self.metres
        var shown = rect
        // A rock that meets the side of the screen runs on past it, so it reads as part of the reef wall.
        let overhang = rect.height * 0.6
        if rect.minX <= 0.5 { shown.origin.x -= overhang; shown.size.width += overhang }
        if rect.maxX >= sim.viewSize.width - 0.5 { shown.size.width += overhang }
        // A little bigger than what Gulp collides with, so Gulp bumps into stone, not water.
        let grow = min(rect.width, rect.height) * 0.04
        shown = shown.insetBy(dx: -grow, dy: -grow)

        let aspect = shown.width / max(shown.height, 1)
        // The kit is built at 1:1, 3:1 and 5.3:1, the shapes the reef chunks make (edge overhang included),
        // so a formation is only ever stretched a little.
        let kind: RockShape.Kind = aspect < 2 ? .boulder : aspect < 4.3 ? .slab : .shelf
        let choices = rockShapes.filter { $0.kind == kind }
        guard !choices.isEmpty else { return Self.placeholderRock(for: rect) }
        // A different pick each dive, so the same reef chunk doesn't always wear the same rocks.
        let shape = choices[(index * 5 + sim.reefID * 3) % choices.count]

        let rock = shape.entity.clone(recursive: true)
        let extents = shape.bounds.extents
        var scale = SIMD3<Float>(Float(shown.width) * m / max(extents.x, 0.001),
                                 Float(shown.height) * m / max(extents.y, 0.001), 0)
        scale.z = min(scale.x, scale.y)
        rock.scale = scale
        if let receiver = seaLightReceiver { Self.setOnModels(receiver, in: rock) }
        // Caustics fade out a little way into the twilight.
        Self.setCustom([Float(sim.course.top(of: .twilight)) * m * 1.3, 0, 0, 0], in: rock)
        // Centred on the rectangle, with its front just behind the haze, so Gulp always draws in front.
        var position = SIMD3<Float>(Float(shown.midX) * m, Float(shown.midY) * m, 0) - shape.bounds.center * scale
        position.z -= extents.z * scale.z / 2 + Self.hazeDepth + 0.05
        rock.position = position
        return rock
    }

    private static func setIntensity(_ intensity: Float, on entity: Entity) {
        guard var light = entity.components[DirectionalLightComponent.self] else { return }
        light.intensity = intensity
        entity.components.set(light)
    }

    /// A soft light (Gulp's light blue unless told otherwise), fading from the middle to nothing at the edge.
    private static func haloMaterial(_ color: UIColor? = nil) -> UnlitMaterial {
        var material = UnlitMaterial(color: color ?? glowColor)
        // Two-sided, so a halo on a creature that turns round still shows.
        material.faceCulling = .none
        if let mask = haloMask {
            material.blending = .transparent(opacity: .init(texture: .init(mask)))
        } else {
            material.blending = .transparent(opacity: 0.2)
        }
        material.writesDepth = false
        return material
    }

    private static let haloMask: TextureResource? = {
        let size = 128
        var pixels = [UInt8](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size {
                let dx = (Float(x) + 0.5) / Float(size) * 2 - 1, dy = (Float(y) + 0.5) / Float(size) * 2 - 1
                let r = min(1, (dx * dx + dy * dy).squareRoot())
                // Bright core, long soft tail: roughly how light falls off in murky water.
                let fall = pow(1 - r, 2.2) * (0.6 + 0.4 * (1 - r))
                pixels[y * size + x] = UInt8(max(0, min(255, fall * 255)))
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: size,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return try? TextureResource(image: image, options: .init(semantic: PhysicallyBasedMaterial.Opacity.textureSemantic))
    }()

    /// How far behind Gulp's centre the haze sits, in metres: behind all of Gulp's body.
    private static let hazeDepth: Float = 0.5

    /// More haze the deeper Gulp goes.
    private static func hazeMaterial(_ sea: UIColor, _ progress: Float) -> UnlitMaterial {
        var material = UnlitMaterial(color: sea)
        material.blending = .transparent(opacity: .init(floatLiteral: 0.18 + 0.17 * progress))
        return material
    }

    // MARK: Sea light

    /// Underwater light from every direction: bright from the surface above, fading to dark below.
    /// Real (scanned) materials look flat lit only by the sun and fill.
    private func addSeaLight() async {
        do {
            let environment: EnvironmentResource
            if let cached = Self.seaLightCache {
                environment = cached
            } else {
                guard let image = Self.seaGradient() else { return }
                environment = try await EnvironmentResource(equirectangular: image, withName: "sea")
                Self.seaLightCache = environment
            }
            seaLight.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: Self.seaLightExponent))
            shownBackdrop = -1
            root.addChild(seaLight)
            seaLightReceiver = ImageBasedLightReceiverComponent(imageBasedLight: seaLight)
        } catch {
            print("[Deepglow] Sea light failed: \(error)")
        }
    }

    /// An equirectangular sky for underwater: top row is straight up.
    private static func seaGradient() -> CGImage? {
        let width = 256, height = 128
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let colours = [UIColor(red: 0.78, green: 0.92, blue: 1.0, alpha: 1).cgColor,   // the surface, above
                       UIColor(red: 0.26, green: 0.48, blue: 0.62, alpha: 1).cgColor,  // open water, level
                       UIColor(red: 0.03, green: 0.06, blue: 0.10, alpha: 1).cgColor]  // the deep, below
        guard let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours as CFArray,
                                        locations: [0, 0.5, 1]) else { return nil }
        // Core Graphics puts y = 0 at the bottom, so draw from the top edge down.
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: height), end: CGPoint(x: 0, y: 0), options: [])
        return context.makeImage()
    }

    // MARK: Scan shader

    /// Scanned rocks: their textures plus caustics (`ReefScan.metal`).
    private static let scanShader = shader(named: "reefScan")
    /// Fungi: their colours plus a glow that grows with depth (`ReefFungus.metal`).
    private static let fungusShader = shader(named: "reefFungus")

    private static func shader(named name: String) -> CustomMaterial.SurfaceShader? {
        guard let library = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary(),
              library.functionNames.contains(name) else { return nil }
        return CustomMaterial.SurfaceShader(named: name, in: library)
    }

    /// Swaps each material in `entity` for the same textures and values drawn by `shader`, opaque (the
    /// shaders don't write opacity, so a material exported as see-through would vanish).
    private static func useShader(_ shader: CustomMaterial.SurfaceShader?, in entity: Entity) {
        if let shader, var model = entity.components[ModelComponent.self] {
            model.materials = model.materials.map { material in
                guard var custom = try? CustomMaterial(from: material, surfaceShader: shader) else { return material }
                custom.blending = .opaque
                return custom
            }
            entity.components.set(model)
        }
        entity.children.forEach { useShader(shader, in: $0) }
    }

    /// Sets the shader's custom value on every custom material in `entity`.
    private static func setCustom(_ value: SIMD4<Float>, in entity: Entity) {
        if var model = entity.components[ModelComponent.self] {
            model.materials = model.materials.map { material in
                guard var custom = material as? CustomMaterial else { return material }
                custom.custom.value = value
                return custom
            }
            entity.components.set(model)
        }
        entity.children.forEach { setCustom(value, in: $0) }
    }

    private static func setOnModels(_ component: some Component, in entity: Entity) {
        if entity.components.has(ModelComponent.self) { entity.components.set(component) }
        entity.children.forEach { setOnModels(component, in: $0) }
    }

    private static func rockMaterial() -> any Material {
        if let library = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary(), library.functionNames.contains("reefRock"),
           let material = try? CustomMaterial(surfaceShader: .init(named: "reefRock", in: library), lightingModel: .lit) {
            return material
        }
        var plain = PhysicallyBasedMaterial()
        plain.baseColor = .init(tint: UIColor(red: 0.55, green: 0.50, blue: 0.56, alpha: 1))
        plain.roughness = 0.9
        return plain
    }

    /// The plain rounded box used if the rock kit didn't load.
    private static func placeholderRock(for rect: CGRect) -> Entity {
        let m = metres
        let corner = Float(DiveSim.cornerRadius(of: rect)) * m
        let depth = Float(min(rect.width, rect.height) * 0.9) * m
        let rock = ModelEntity(mesh: .generateBox(width: Float(rect.width) * m, height: Float(rect.height) * m,
                                                  depth: depth, cornerRadius: corner),
                               materials: [rockMaterial()])
        rock.position = [Float(rect.midX) * m, Float(rect.midY) * m, -depth / 2 - hazeDepth - 0.05]
        return rock
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var (ar, ag, ab, aa): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (br, bg, bb, ba): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        a.getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
        b.getRed(&br, green: &bg, blue: &bb, alpha: &ba)
        return UIColor(red: ar + (br - ar) * t, green: ag + (bg - ag) * t, blue: ab + (bb - ab) * t, alpha: 1)
    }
}

/// A small repeatable random source, so the same rock gets the same decoration for a whole dive.
private struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }

    /// SplitMix64.
    private mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0 up to (not including) `n`.
    mutating func int(_ n: Int) -> Int { Int(next() % UInt64(max(n, 1))) }
    mutating func float(_ low: Float, _ high: Float) -> Float {
        low + (high - low) * Float(next() >> 40) / Float(1 << 24)
    }
    mutating func cgFloat(_ low: CGFloat, _ high: CGFloat) -> CGFloat {
        CGFloat(float(Float(low), Float(high)))
    }
}
