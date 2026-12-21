import SwiftUI
import UIKit

/// A view-identity lease prevents duplicate SwiftUI appearance callbacks from
/// incrementing/decrementing the orientation lock more than once.
struct SodaOrientationLeaseState {
    private var tokens: Set<UUID> = []

    mutating func acquire(_ token: UUID) -> Bool {
        let wasEmpty = tokens.isEmpty
        tokens.insert(token)
        return wasEmpty && !tokens.isEmpty
    }

    /// Returns true only when a real release removed the final active lease.
    mutating func release(_ token: UUID) -> Bool {
        guard tokens.remove(token) != nil else { return false }
        return tokens.isEmpty
    }

    var isEmpty: Bool { tokens.isEmpty }
}

/// Keeps portrait as the normal app orientation and temporarily
/// requests landscape while either native Cover Flow surface is visible.
enum SodaOrientationController {
    private(set) static var supportedMask: UIInterfaceOrientationMask = .allButUpsideDown
    private static var activeLeases = SodaOrientationLeaseState()
    private static var restoreWorkItem: DispatchWorkItem?

    static func enterCoverFlow(token: UUID) {
        let becameActive = activeLeases.acquire(token)
        restoreWorkItem?.cancel()
        restoreWorkItem = nil
        if becameActive { apply(.landscape) }
    }

    static func leaveCoverFlow(token: UUID) {
        guard activeLeases.release(token) else { return }

        // A library flow can present the queue flow full-screen.
        // Delay restoration slightly so the next Cover Flow surface
        // can acquire the landscape lock without a visible rotation flash.
        let work = DispatchWorkItem {
            guard activeLeases.isEmpty else { return }
            apply(.portrait)
            restoreWorkItem = nil
        }
        restoreWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private static func apply(_ mask: UIInterfaceOrientationMask) {
        supportedMask = mask
        guard #available(iOS 16.0, *) else {
            if mask == .landscape {
                UIDevice.current.setValue(
                    UIInterfaceOrientation.landscapeRight.rawValue,
                    forKey: "orientation"
                )
            } else {
                UIDevice.current.setValue(
                    UIInterfaceOrientation.portrait.rawValue,
                    forKey: "orientation"
                )
            }
            UIViewController.attemptRotationToDeviceOrientation()
            return
        }

        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in
                // The system may reject a geometry request during a transition.
                // The app delegate's mask remains updated for the next layout pass.
            }
        }
    }
}

final class SodaApplicationDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        SodaOrientationController.supportedMask
    }
}
