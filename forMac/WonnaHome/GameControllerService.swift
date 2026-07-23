import Foundation
import GameController

// Lets a connected gamepad's D-pad drive the vacuum (siid 8 "direction-key" — see
// VACUUM_SETUP.md for the confirmed 0=left/1=right/2=forward mapping). A single
// direction-key write only nudges the robot a little, so a held direction is repeated
// on a timer until the pad is released/centered.
final class GameControllerService: ObservableObject {
    @Published var isConnected = false
    @Published var controllerName = ""

    var onDirection: ((VacuumDirection) -> Void)?

    private var repeatTimer: Timer?
    private var activeDirection: VacuumDirection?

    init() {
        NotificationCenter.default.addObserver(self, selector: #selector(handleConnect), name: .GCControllerDidConnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(handleDisconnect), name: .GCControllerDidDisconnect, object: nil)
        GCController.startWirelessControllerDiscovery(completionHandler: nil)
        if let controller = GCController.controllers().first {
            attach(controller)
        }
    }

    @objc private func handleConnect(_ note: Notification) {
        guard let controller = note.object as? GCController else { return }
        DispatchQueue.main.async { self.attach(controller) }
    }

    @objc private func handleDisconnect(_ note: Notification) {
        DispatchQueue.main.async {
            self.isConnected = false
            self.controllerName = ""
            self.stopRepeating()
        }
    }

    private func attach(_ controller: GCController) {
        isConnected = true
        controllerName = controller.vendorName ?? "Gamepad"

        controller.extendedGamepad?.dpad.valueChangedHandler = { [weak self] _, x, y in
            DispatchQueue.main.async { self?.handleDpad(x: x, y: y) }
        }
    }

    private func handleDpad(x: Float, y: Float) {
        let threshold: Float = 0.5
        let direction: VacuumDirection?
        if y > threshold {
            direction = .forward
        } else if x < -threshold {
            direction = .left
        } else if x > threshold {
            direction = .right
        } else {
            direction = nil // centered, or down (no confirmed "backward" mapping to send)
        }

        if let direction {
            startRepeating(direction)
        } else {
            stopRepeating()
        }
    }

    private func startRepeating(_ direction: VacuumDirection) {
        guard direction != activeDirection else { return }
        activeDirection = direction
        onDirection?(direction)
        repeatTimer?.invalidate()
        let timer = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in
            guard let self, let current = self.activeDirection else { return }
            self.onDirection?(current)
        }
        RunLoop.main.add(timer, forMode: .common)
        repeatTimer = timer
    }

    private func stopRepeating() {
        activeDirection = nil
        repeatTimer?.invalidate()
        repeatTimer = nil
    }
}
