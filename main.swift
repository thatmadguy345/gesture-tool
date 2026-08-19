import Foundation
import CoreGraphics
import AppKit
import QuartzCore
import ApplicationServices

final class DebugLog {
    static let shared = DebugLog()
    private let lock = NSLock()
    private var lines = 0
    private let limit = 1000

    func write(_ message: String) {
        lock.lock(); defer { lock.unlock() }
        guard lines < limit else { return }
        lines += 1
        let line = "\(Date()) \(message)\n"
        let url = URL(fileURLWithPath: "/tmp/trackpad_gestures.log")
        if let data = line.data(using: .utf8) {
            if FileManager.default.fileExists(atPath: url.path), let handle = try? FileHandle(forWritingTo: url) {
                try? handle.seekToEnd(); try? handle.write(contentsOf: data); try? handle.close()
            } else {
                try? data.write(to: url)
            }
        }
    }
}

// ============================================================
// MARK: - MultitouchSupport private framework types
// ============================================================

typealias MTDeviceRef = UnsafeMutableRawPointer

struct MTPoint {
    var x: Float
    var y: Float
}

struct MTVector {
    var position: MTPoint
    var velocity: MTPoint
}

// This layout follows the commonly documented/reverse-engineered
// MultitouchSupport MTTouch structure.
//
// IMPORTANT:
// MultitouchSupport is a private macOS framework, so Apple can
// change this layout between OS releases.
struct MTTouch {
    var frame: Int32
    var timestamp: Double
    var identifier: Int32
    var state: Int32
    var unknown1: Int32
    var unknown2: Int32

    var normalizedVector: MTVector

    var zTotal: Float
    var unknown3: Int32

    var angle: Float
    var majorAxis: Float
    var minorAxis: Float

    var absoluteVector: MTVector

    var unknown4: Int32
    var unknown5: Int32

    var zDensity: Float
}

// The important bit:
// use UnsafeMutableRawPointer for the touch-array parameter.
//
// A typed `UnsafeMutablePointer<MTTouch>` inside the C callback
// was what caused your `@convention(c)` compiler error.
typealias MTContactCallbackFunction = @convention(c) (
    UnsafeMutableRawPointer?,
    UnsafeMutableRawPointer?,
    Int32,
    Double,
    Int32
) -> Int32


// ============================================================
// MARK: - MultitouchSupport loader
// ============================================================

final class MultitouchSupport {

    private let handle: UnsafeMutableRawPointer

    private let createDefault:
        @convention(c) () -> MTDeviceRef?

    private let registerCallback:
        @convention(c) (
            MTDeviceRef?,
            MTContactCallbackFunction?
        ) -> Void

    private let deviceStart:
        @convention(c) (
            MTDeviceRef?,
            Int32
        ) -> Void

    private let deviceStop:
        @convention(c) (
            MTDeviceRef?
        ) -> Void

    private var device: MTDeviceRef?

    init?() {
        let frameworkPath =
            "/System/Library/PrivateFrameworks/" +
            "MultitouchSupport.framework/MultitouchSupport"

        guard let h = dlopen(frameworkPath, RTLD_LAZY) else {
            if let error = dlerror() {
                print(
                    "Could not load MultitouchSupport.framework: " +
                    String(cString: error)
                )
            } else {
                print("Could not load MultitouchSupport.framework.")
            }

            return nil
        }

        handle = h

        guard
            let createSym = dlsym(h, "MTDeviceCreateDefault"),
            let registerSym = dlsym(h, "MTRegisterContactFrameCallback"),
            let startSym = dlsym(h, "MTDeviceStart"),
            let stopSym = dlsym(h, "MTDeviceStop")
        else {
            print("Could not find required MultitouchSupport symbols.")
            return nil
        }

        createDefault = unsafeBitCast(
            createSym,
            to: (@convention(c) () -> MTDeviceRef?).self
        )

        registerCallback = unsafeBitCast(
            registerSym,
            to: (
                @convention(c) (
                    MTDeviceRef?,
                    MTContactCallbackFunction?
                ) -> Void
            ).self
        )

        deviceStart = unsafeBitCast(
            startSym,
            to: (
                @convention(c) (
                    MTDeviceRef?,
                    Int32
                ) -> Void
            ).self
        )

        deviceStop = unsafeBitCast(
            stopSym,
            to: (
                @convention(c) (
                    MTDeviceRef?
                ) -> Void
            ).self
        )
    }

    func start(callback: MTContactCallbackFunction) {
        device = createDefault()

        guard let device else {
            print("MTDeviceCreateDefault returned nil.")
            print("No usable trackpad device was found.")
            return
        }

        registerCallback(device, callback)
        deviceStart(device, 0)

        print("========================================")
        print(" Configurable trackpad gestures are running")
        print("========================================")
        print(" Configure gestures from the menu-bar icon")
        print()
    }

    func stop() {
        guard let device else {
            return
        }

        deviceStop(device)
    }

    deinit {
        stop()
        dlclose(handle)
    }
}


// ============================================================
// MARK: - Configurable gesture model
// ============================================================

enum GestureKind: String, Codable, CaseIterable {
    case twoFingerHorizontal
    case rightEdgeVertical
    case leftEdgeVertical
    case fourFingerTap

    var title: String {
        switch self {
        case .twoFingerHorizontal: return "Two-finger horizontal swipe"
        case .rightEdgeVertical: return "One-finger right-edge slider"
        case .leftEdgeVertical: return "One-finger left-edge slider"
        case .fourFingerTap: return "Four-finger tap"
        }
    }
}

enum ActionKind: String, Codable, CaseIterable {
    case volume
    case brightness
    case mediaPlayPause

    var title: String {
        switch self {
        case .volume: return "Volume"
        case .brightness: return "Brightness"
        case .mediaPlayPause: return "Play/Pause media"
        }
    }
}

struct GestureConfiguration: Codable, Identifiable {
    var id = UUID()
    var name: String
    var gesture: GestureKind
    var action: ActionKind
    var enabled = true
    var sensitivity: Double = 70

    init(id: UUID = UUID(), name: String, gesture: GestureKind, action: ActionKind, enabled: Bool = true, sensitivity: Double = 70) {
        self.id = id
        self.name = name
        self.gesture = gesture
        self.action = action
        self.enabled = enabled
        self.sensitivity = sensitivity
    }
}

final class ConfigurationStore {
    private let key = "gestureConfigurations"
    private(set) var configurations: [GestureConfiguration]

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([GestureConfiguration].self, from: data),
           !saved.isEmpty {
            configurations = saved
            if !configurations.contains(where: { $0.gesture == .fourFingerTap }) {
                configurations.append(
                    GestureConfiguration(
                        name: "Play/Pause",
                        gesture: .fourFingerTap,
                        action: .mediaPlayPause
                    )
                )
                save(configurations)
            }
        } else {
            configurations = [
                GestureConfiguration(name: "Volume", gesture: .twoFingerHorizontal, action: .volume),
                GestureConfiguration(name: "Brightness (right edge)", gesture: .rightEdgeVertical, action: .brightness),
                GestureConfiguration(name: "Brightness (left edge)", gesture: .leftEdgeVertical, action: .brightness),
                GestureConfiguration(name: "Play/Pause", gesture: .fourFingerTap, action: .mediaPlayPause)
            ]
        }
    }

    func save(_ configurations: [GestureConfiguration]) {
        self.configurations = configurations
        if let data = try? JSONEncoder().encode(configurations) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

// ============================================================
// MARK: - Configurable gesture recognizer
// ============================================================

final class ConfigurableGestureRecognizer {
    private let store: ConfigurationStore
    private var activeGesture: GestureKind?
    private var lastPosition: MTPoint?
    private var previousFingerPositions: [Int32: MTPoint] = [:]
    private var activeTouchIdentifiers: Set<Int32> = []
    private var accumulatedDelta = 0.0
    private var tapCandidate = false
    private var tapStartTime: TimeInterval = 0
    private var tapMaximumMovement: Float = 0
    private var tapStartPosition = MTPoint(x: 0, y: 0)

    init(store: ConfigurationStore) { self.store = store }

    func processEmptyFrame() {
        DebugLog.shared.write("empty callback")
        finishFourFingerTap()
        reset()
    }

    func process(touches: UnsafeMutablePointer<MTTouch>, count: Int) {
        DebugLog.shared.write("callback count=\(count)")
        let active = (0..<count).compactMap { index -> MTTouch? in
            touches[index].state == 4 ? touches[index] : nil
        }
        if tapCandidate && active.count != 4 {
            finishFourFingerTap()
            reset()
            return
        }
        if !active.isEmpty {
            let details = active.map { "id=\($0.identifier) state=\($0.state) x=\($0.normalizedVector.position.x) y=\($0.normalizedVector.position.y)" }.joined(separator: " | ")
            DebugLog.shared.write("active \(details)")
        }
        guard !active.isEmpty else { reset(); return }

        let currentIdentifiers = Set(active.map(\.identifier))

        // A changed contact set means the previous gesture ended (or a new
        // finger was added). Classify the new contact set from scratch.
        if !activeTouchIdentifiers.isEmpty && currentIdentifiers != activeTouchIdentifiers {
            reset()
        }

        let selectedConfiguration: GestureConfiguration?
        if let activeGesture {
            selectedConfiguration = store.configurations.first {
                $0.enabled && $0.gesture == activeGesture
            }
        } else {
            selectedConfiguration = configuration(for: active)
        }

        guard let selectedConfiguration else {
            DebugLog.shared.write("no configuration for active touch set")
            reset(); return
        }
        DebugLog.shared.write("selected \(selectedConfiguration.gesture.rawValue) -> \(selectedConfiguration.action.rawValue)")

        let average = MTPoint(
            x: active.map { $0.normalizedVector.position.x }.reduce(0, +) / Float(active.count),
            y: active.map { $0.normalizedVector.position.y }.reduce(0, +) / Float(active.count)
        )
        let current = Dictionary(uniqueKeysWithValues: active.map { ($0.identifier, $0.normalizedVector.position) })

        if selectedConfiguration.gesture == .fourFingerTap {
            if activeGesture != .fourFingerTap || lastPosition == nil {
                activeGesture = .fourFingerTap
                lastPosition = average
                previousFingerPositions = current
                activeTouchIdentifiers = currentIdentifiers
                tapCandidate = true
                tapStartTime = CACurrentMediaTime()
                tapStartPosition = average
                tapMaximumMovement = 0
                return
            }

            tapMaximumMovement = max(abs(average.x - tapStartPosition.x), abs(average.y - tapStartPosition.y))
            self.lastPosition = average
            previousFingerPositions = current
            return
        }

        if activeGesture != selectedConfiguration.gesture || lastPosition == nil {
            activeGesture = selectedConfiguration.gesture
            lastPosition = average
            previousFingerPositions = current
            activeTouchIdentifiers = currentIdentifiers
            accumulatedDelta = 0
            return
        }

        guard let lastPosition else { return }
        let dx = average.x - lastPosition.x
        let dy = average.y - lastPosition.y
        self.lastPosition = average

        if selectedConfiguration.gesture == .twoFingerHorizontal {
            guard synchronizedHorizontalMotion(active: active, current: current), abs(dx) > abs(dy) * 2 else {
                DebugLog.shared.write("blocked two-finger dx=\(dx) dy=\(dy)")
                previousFingerPositions = current; return
            }
            accumulatedDelta += Double(dx) * selectedConfiguration.sensitivity
        } else {
            guard abs(dy) > abs(dx) else { previousFingerPositions = current; return }
            accumulatedDelta += Double(dy) * selectedConfiguration.sensitivity
        }
        previousFingerPositions = current

        let steps = Int(accumulatedDelta.rounded(.towardZero))
        guard steps != 0 else { return }
        accumulatedDelta -= Double(steps)
        DebugLog.shared.write("emit action=\(selectedConfiguration.action.rawValue) steps=\(steps) dx=\(dx) dy=\(dy)")
        ActionExecutor.apply(selectedConfiguration.action, steps: steps)
    }

    private func configuration(for touches: [MTTouch]) -> GestureConfiguration? {
        let enabled = store.configurations.filter(\.enabled)
        if touches.count == 4 {
            return enabled.first { $0.gesture == .fourFingerTap }
                ?? GestureConfiguration(name: "Play/Pause", gesture: .fourFingerTap, action: .mediaPlayPause)
        }
        if touches.count == 2 { return enabled.first { $0.gesture == .twoFingerHorizontal } }
        guard touches.count == 1, let x = touches.first?.normalizedVector.position.x else { return nil }
        if x >= 0.90 { return enabled.first { $0.gesture == .rightEdgeVertical } }
        if x <= 0.10 { return enabled.first { $0.gesture == .leftEdgeVertical } }
        return nil
    }

    private func synchronizedHorizontalMotion(active: [MTTouch], current: [Int32: MTPoint]) -> Bool {
        guard active.count == 2, previousFingerPositions.count == 2 else { return false }
        let velocities = active.compactMap { touch -> Double? in
            guard let old = previousFingerPositions[touch.identifier], let now = current[touch.identifier] else { return nil }
            return abs(Double(now.x - old.x))
        }
        guard velocities.count == 2 else { return false }
        let maximum = max(velocities[0], velocities[1])
        return maximum > 0.001 && (maximum - min(velocities[0], velocities[1])) / maximum <= 0.35
    }

    private func reset() {
        activeGesture = nil
        lastPosition = nil
        previousFingerPositions.removeAll()
        activeTouchIdentifiers.removeAll()
        accumulatedDelta = 0
        tapCandidate = false
        tapStartTime = 0
        tapMaximumMovement = 0
        tapStartPosition = MTPoint(x: 0, y: 0)
    }

    private func finishFourFingerTap() {
        guard tapCandidate,
              activeGesture == .fourFingerTap,
              CACurrentMediaTime() - tapStartTime <= 0.6,
              tapMaximumMovement <= 0.02,
              let configuration = store.configurations.first(where: { $0.enabled && $0.gesture == .fourFingerTap }) else {
            return
        }
        DebugLog.shared.write("four-finger tap recognized")
        ActionExecutor.apply(configuration.action, steps: 1)
    }
}

enum ActionExecutor {
    static func apply(_ action: ActionKind, steps: Int) {
        DebugLog.shared.write("apply action=\(action.rawValue) steps=\(steps)")
        switch action {
        case .volume:
            for _ in 0..<abs(steps) {
                steps > 0 ? VolumeController.volumeUp() : VolumeController.volumeDown()
            }
        case .brightness:
            BrightnessController.adjust(steps: steps)
        case .mediaPlayPause:
            MediaKeyController.send(16) // NX_KEYTYPE_PLAY
        }
    }
}

enum BrightnessController {
    // NX_KEYTYPE_BRIGHTNESS_UP / DOWN. Using the system media keys keeps
    // brightness changes synchronized with macOS and displays its HUD.
    static func adjust(steps: Int) {
        let keyCode = steps > 0 ? 2 : 3
        for _ in 0..<abs(steps) {
            MediaKeyController.send(keyCode)
        }
    }
}

enum MediaKeyController {
    static func send(_ keyCode: Int) {
        let keyDownData = (keyCode << 16) | (0xA << 8)
        let keyUpData = (keyCode << 16) | (0xB << 8)
        guard let keyDownEvent = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: keyDownData, data2: -1),
              let keyUpEvent = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: keyUpData, data2: -1) else {
            DebugLog.shared.write("media key creation failed key=\(keyCode)")
            return
        }
        guard let keyDownCGEvent = keyDownEvent.cgEvent,
              let keyUpCGEvent = keyUpEvent.cgEvent else {
            DebugLog.shared.write("media key CGEvent conversion failed key=\(keyCode)")
            return
        }
        DebugLog.shared.write("post media key=\(keyCode)")
        keyDownCGEvent.post(tap: .cghidEventTap)
        usleep(20_000)
        keyUpCGEvent.post(tap: .cghidEventTap)
    }
}

// ============================================================
// MARK: - Legacy recognizer (kept below for reference)
// ============================================================

final class GestureRecognizer {

    private var gestureActive = false
    private var volumeGestureActive = false

    private var startX: Float = 0
    private var startY: Float = 0

    private var lastX: Float = 0
    private var lastTime: TimeInterval = 0

    private var accumulatedVolumeSteps: Double = 0

    // Previous positions for each finger.
    //
    // We keep them separately instead of only tracking the average,
    // so we can make sure both fingers are actually participating
    // in the gesture.
    private var previousFingerPositions: [Int32: MTPoint] = [:]


    // =========================================================
    // Tuning
    // =========================================================

    // Minimum horizontal movement before volume control starts.
    //
    // 0.025 = 2.5% of the normalized trackpad width.
    private let minimumHorizontalMovement: Float = 0.025

    // Horizontal movement must dominate vertical movement.
    private let horizontalDominanceRatio: Float = 2.0

    // Ignore tiny movement/noise for the average gesture.
    private let deadZone: Float = 0.002

    // Minimum movement each finger must make before the gesture
    // can be considered synchronized.
    private let minimumFingerMovement: Float = 0.001

    // Maximum allowed difference between the two finger speeds.
    //
    // 0.0 = speeds must be identical
    // 0.25 = up to 25% difference
    // 0.35 = up to 35% difference
    //
    // A higher value feels more forgiving but is more likely to
    // allow one finger to lag behind.
    private let maximumFingerSpeedDifference: Double = 0.35

    // Base sensitivity.
    private let baseSensitivity: Double = 70.0

    // Fast movement can increase sensitivity up to this multiplier.
    private let maximumVelocityMultiplier: Double = 3.0

    // Horizontal speed at which maximum boost is reached.
    private let velocityForMaximumBoost: Double = 1.2


    // =========================================================
    // Process one multitouch frame
    // =========================================================

    func process(
        touches: UnsafeMutablePointer<MTTouch>,
        count: Int
    ) {

        // -----------------------------------------------------
        // Exactly TWO fingers.
        // -----------------------------------------------------

        let activeTouches = (0..<count).compactMap {
            index -> MTTouch? in

            let touch = touches[index]

            guard touch.state == 4 else {
                return nil
            }

            return touch
        }

        guard activeTouches.count == 2 else {
            reset()
            return
        }

        // -----------------------------------------------------
        // Track each finger independently.
        // -----------------------------------------------------

        var currentFingerPositions: [Int32: MTPoint] = [:]

        for touch in activeTouches {
            currentFingerPositions[touch.identifier] =
                touch.normalizedVector.position
        }

        // -----------------------------------------------------
        // First frame of a gesture.
        //
        // We need a previous position for each finger before we
        // can compare their movement and speed.
        // -----------------------------------------------------

        let averageX =
            activeTouches
                .map { $0.normalizedVector.position.x }
                .reduce(0, +)
            / Float(activeTouches.count)

        let averageY =
            activeTouches
                .map { $0.normalizedVector.position.y }
                .reduce(0, +)
            / Float(activeTouches.count)

        let now = CACurrentMediaTime()

        if !gestureActive {

            gestureActive = true
            volumeGestureActive = false

            startX = averageX
            startY = averageY

            lastX = averageX
            lastTime = now

            accumulatedVolumeSteps = 0

            previousFingerPositions = currentFingerPositions

            return
        }

        // -----------------------------------------------------
        // Movement since previous frame.
        // -----------------------------------------------------

        let movementSinceLastFrame =
            averageX - lastX

        let dt =
            now - lastTime

        var horizontalVelocity: Double = 0

        if dt > 0 {
            horizontalVelocity =
                Double(movementSinceLastFrame) / dt
        }

        lastX = averageX
        lastTime = now

        // -----------------------------------------------------
        // Check whether both fingers are moving together.
        //
        // This is especially important for preventing:
        //
        // Finger 1: moving
        // Finger 2: stationary
        //
        // from producing volume changes.
        // -----------------------------------------------------

        var fingersAreMovingTogether = false

        if dt > 0 && previousFingerPositions.count == 2 {

            var fingerVelocities: [(x: Double, y: Double, speed: Double)] = []

            for touch in activeTouches {

                guard
                    let previousPosition =
                        previousFingerPositions[touch.identifier]
                else {
                    continue
                }

                let currentPosition =
                    touch.normalizedVector.position

                let dx =
                    Double(currentPosition.x - previousPosition.x)

                let dy =
                    Double(currentPosition.y - previousPosition.y)

                let vx = dx / dt
                let vy = dy / dt

                let speed =
                    sqrt(
                        vx * vx +
                        vy * vy
                    )

                fingerVelocities.append(
                    (
                        x: vx,
                        y: vy,
                        speed: speed
                    )
                )
            }

            if fingerVelocities.count == 2 {

                let finger1 = fingerVelocities[0]
                let finger2 = fingerVelocities[1]

                // Both fingers need meaningful movement.
                let finger1Moving =
                    finger1.speed >=
                    Double(minimumFingerMovement) / dt

                let finger2Moving =
                    finger2.speed >=
                    Double(minimumFingerMovement) / dt

                // Compare the two speeds using the larger speed
                // as the reference. This prevents a stationary or
                // very slow finger from passing the check.
                let maximumSpeed =
                    max(
                        finger1.speed,
                        finger2.speed
                    )

                let minimumSpeed =
                    min(
                        finger1.speed,
                        finger2.speed
                    )

                let speedDifferenceRatio: Double

                if maximumSpeed > 0 {
                    speedDifferenceRatio =
                        (maximumSpeed - minimumSpeed) /
                        maximumSpeed
                } else {
                    speedDifferenceRatio = 1.0
                }

                let similarSpeeds =
                    speedDifferenceRatio <=
                    maximumFingerSpeedDifference

                // Both fingers must move horizontally in the same
                // direction. This rejects cases where one finger
                // moves horizontally while the other is mostly
                // stationary or moving in another direction.
                let sameHorizontalDirection =
                    abs(finger1.x) > 0 &&
                    abs(finger2.x) > 0 &&
                    (
                        (finger1.x > 0 && finger2.x > 0) ||
                        (finger1.x < 0 && finger2.x < 0)
                    )

                fingersAreMovingTogether =
                    finger1Moving &&
                    finger2Moving &&
                    similarSpeeds &&
                    sameHorizontalDirection
            }
        }

        previousFingerPositions = currentFingerPositions

        // -----------------------------------------------------
        // Total movement since gesture started.
        // -----------------------------------------------------

        let totalX =
            averageX - startX

        let totalY =
            averageY - startY

        let absX =
            abs(totalX)

        let absY =
            abs(totalY)

        // -----------------------------------------------------
        // Ignore tiny movement.
        // -----------------------------------------------------

        guard absX >= deadZone else {
            return
        }

        // -----------------------------------------------------
        // Don't activate on a vertical gesture.
        // -----------------------------------------------------

        if !volumeGestureActive {

            // Both fingers must be actively participating before
            // the gesture can become a volume gesture.
            guard fingersAreMovingTogether else {
                return
            }

            let enoughHorizontalMovement =
                absX >= minimumHorizontalMovement

            let mostlyHorizontal =
                absX >= absY * horizontalDominanceRatio

            guard
                enoughHorizontalMovement &&
                mostlyHorizontal
            else {
                return
            }

            volumeGestureActive = true

            print(
                String(
                    format:
                    "Horizontal volume gesture started: X=%.3f Y=%.3f",
                    totalX,
                    totalY
                )
            )
        }

        // -----------------------------------------------------
        // Once the gesture has been activated, continue using
        // the average movement for smooth volume control.
        //
        // The synchronization check above prevents accidental
        // activation from a stationary/slow finger.
        // -----------------------------------------------------

        // -----------------------------------------------------
        // Velocity-aware sensitivity.
        // -----------------------------------------------------

        let speed =
            abs(horizontalVelocity)

        let velocityRatio =
            min(
                speed / velocityForMaximumBoost,
                1.0
            )

        let sensitivityMultiplier =
            1.0 +
            velocityRatio *
            (maximumVelocityMultiplier - 1.0)

        // -----------------------------------------------------
        // Convert horizontal movement to volume.
        //
        // RIGHT = positive X = volume UP
        // LEFT  = negative X = volume DOWN
        // -----------------------------------------------------

        let volumeChange =
            Double(movementSinceLastFrame) *
            baseSensitivity *
            sensitivityMultiplier

        accumulatedVolumeSteps += volumeChange

        // -----------------------------------------------------
        // Only emit whole volume steps.
        // Keep fractional remainder.
        // -----------------------------------------------------

        let steps =
            Int(
                accumulatedVolumeSteps.rounded(
                    .towardZero
                )
            )

        guard steps != 0 else {
            return
        }

        accumulatedVolumeSteps -= Double(steps)

        // -----------------------------------------------------
        // Apply volume.
        // -----------------------------------------------------

        if steps > 0 {

            for _ in 0..<steps {
                VolumeController.volumeUp()
            }

        } else {

            for _ in 0..<(-steps) {
                VolumeController.volumeDown()
            }
        }

        print(
            String(
                format:
                "ΔX=%.4f velocity=%.2f sensitivity=%.2fx volume=%+d",
                movementSinceLastFrame,
                speed,
                sensitivityMultiplier,
                steps
            )
        )
    }


    // =========================================================
    // Reset
    // =========================================================

    private func reset() {

        if volumeGestureActive {
            print("Volume gesture ended")
        }

        gestureActive = false
        volumeGestureActive = false

        startX = 0
        startY = 0

        lastX = 0
        lastTime = 0

        accumulatedVolumeSteps = 0

        previousFingerPositions.removeAll()
    }
}

// ============================================================
// MARK: - Volume control
// ============================================================

enum VolumeController {

    private static let volumeUpKey: Int = 0
    private static let volumeDownKey: Int = 1

    static func volumeUp() {
        MediaKeyController.send(volumeUpKey)
    }

    static func volumeDown() {
        MediaKeyController.send(volumeDownKey)
    }
}

// ============================================================
// MARK: - Menu-bar app
// ============================================================
//
// The callback is a C function pointer and cannot capture a Swift
// local variable, so we keep the recognizer here.
//

let configurationStore = ConfigurationStore()
let gestureRecognizer = ConfigurableGestureRecognizer(store: configurationStore)

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var multitouch: MultitouchSupport?
    private var statusItem: NSStatusItem!
    private var editor: ConfigurationEditor?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.title = "⌁"
        rebuildMenu()

        // Request this after the app has entered the run loop so macOS can
        // present its Accessibility/Post Events consent UI correctly.
        DispatchQueue.main.async {
            let accessibilityOptions = [
                kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true
            ] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(accessibilityOptions)

            if !CGPreflightPostEventAccess() {
                DebugLog.shared.write("post-event access unavailable; requesting permission")
                CGRequestPostEventAccess()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    if !CGPreflightPostEventAccess() {
                        self?.showPostEventPermissionAlert()
                    }
                }
            } else {
                DebugLog.shared.write("post-event access granted")
            }
        }

        guard let multitouch = MultitouchSupport() else {
            showError("Could not load MultitouchSupport. Grant this app Input Monitoring permission in System Settings > Privacy & Security.")
            return
        }
        self.multitouch = multitouch
        multitouch.start(callback: frameCallback)
    }

    func rebuildMenu() {
        let menu = NSMenu()
        let enabled = configurationStore.configurations.filter(\.enabled).count
        menu.addItem(withTitle: "Trackpad Gestures (\(enabled) active)", action: nil, keyEquivalent: "")
        menu.addItem(.separator())
        let edit = menu.addItem(withTitle: "Edit Gesture Configurations…", action: #selector(editConfigurations), keyEquivalent: ",")
        edit.target = self
        let quit = menu.addItem(withTitle: "Quit", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        statusItem.menu = menu
    }

    @objc private func editConfigurations() {
        editor = ConfigurationEditor(store: configurationStore) { [weak self] in self?.rebuildMenu() }
        editor?.show()
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func showError(_ message: String) {
        let alert = NSAlert(); alert.messageText = "Trackpad Gestures"; alert.informativeText = message; alert.runModal()
    }

    private func showPostEventPermissionAlert() {
        let alert = NSAlert()
        alert.messageText = "Permission required"
        alert.informativeText = "Trackpad Gestures can see touches, but macOS is blocking its volume, brightness, and media controls. Enable this app under Privacy & Security → Accessibility, then relaunch it."
        alert.addButton(withTitle: "Open Accessibility Settings")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

final class ConfigurationEditor: NSWindowController {
    private let store: ConfigurationStore
    private var rows: [(gesture: NSPopUpButton, action: NSPopUpButton, enabled: NSButton)] = []
    private let stack = NSStackView()
    private let onSave: () -> Void

    init(store: ConfigurationStore, onSave: @escaping () -> Void) {
        self.store = store; self.onSave = onSave
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 330), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Gesture Configurations"; window.center()
        super.init(window: window)
        build()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show() { window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }

    private func build() {
        stack.orientation = .vertical; stack.spacing = 10; stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        window?.contentView = stack
        let heading = NSTextField(labelWithString: "Choose a gesture and the action it controls")
        heading.font = .boldSystemFont(ofSize: 14); stack.addArrangedSubview(heading)
        for config in store.configurations { addConfigurationRow(config) }
        let buttons = NSStackView(); buttons.orientation = .horizontal; buttons.spacing = 8
        let add = NSButton(title: "Add configuration", target: self, action: #selector(addRowButton)); let save = NSButton(title: "Save", target: self, action: #selector(save)); save.keyEquivalent = "\r"
        buttons.addArrangedSubview(add); buttons.addArrangedSubview(NSView()); buttons.addArrangedSubview(save); stack.addArrangedSubview(buttons)
    }

    private func addConfigurationRow(_ config: GestureConfiguration) {
        let row = NSStackView(); row.orientation = .horizontal; row.spacing = 8
        let gesture = NSPopUpButton(); GestureKind.allCases.forEach { gesture.addItem(withTitle: $0.title) }; gesture.selectItem(withTitle: config.gesture.title)
        let action = NSPopUpButton(); ActionKind.allCases.forEach { action.addItem(withTitle: $0.title) }; action.selectItem(withTitle: config.action.title)
        let enabled = NSButton(checkboxWithTitle: "Enabled", target: nil, action: nil); enabled.state = config.enabled ? .on : .off
        gesture.widthAnchor.constraint(equalToConstant: 260).isActive = true; action.widthAnchor.constraint(equalToConstant: 130).isActive = true
        row.addArrangedSubview(gesture); row.addArrangedSubview(action); row.addArrangedSubview(enabled); stack.addArrangedSubview(row); rows.append((gesture, action, enabled))
    }

    @objc private func addRowButton() { addConfigurationRow(GestureConfiguration(name: "New gesture", gesture: .rightEdgeVertical, action: .brightness)); window?.contentView?.layoutSubtreeIfNeeded() }

    @objc private func save() {
        let configurations = rows.map { row in
            GestureConfiguration(name: row.gesture.titleOfSelectedItem ?? "Gesture", gesture: GestureKind.allCases.first { $0.title == row.gesture.titleOfSelectedItem } ?? .twoFingerHorizontal, action: ActionKind.allCases.first { $0.title == row.action.titleOfSelectedItem } ?? .volume, enabled: row.enabled.state == .on)
        }
        store.save(configurations); onSave(); window?.close()
    }
}


// ============================================================
// MARK: - C callback
// ============================================================

let frameCallback: MTContactCallbackFunction = {
    _,
    touchesRaw,
    numberOfTouches,
    _,
    _
    in

    guard let touchesRaw else {
        gestureRecognizer.processEmptyFrame()
        return 0
    }

    // Convert the untyped C pointer into the reverse-engineered
    // MTTouch array.
    let touches = touchesRaw.assumingMemoryBound(
        to: MTTouch.self
    )

    gestureRecognizer.process(touches: touches, count: Int(numberOfTouches))

    return 0
}


// ============================================================
// MARK: - Start the menu-bar application
// ============================================================

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.run()
