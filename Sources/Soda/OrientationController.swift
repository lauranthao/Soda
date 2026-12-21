import SwiftUI
import UIKit

/// Keeps portrait as the normal app orientation and temporarily
/// requests landscape while either native Cover Flow surface is visible.
enum SodaOrientationController {
    private(set) static var supportedMask: UIInterfaceOrientationMask = .allButUpsideDown
    private static var activeCoverFlowCount = 0
    private static var restoreWorkItem: DispatchWorkItem?

    static func enterCoverFlow() {
        activeCoverFlowCount += 1
        restoreWorkItem?.cancel()
        restoreWorkItem = nil
        apply(.landscape)
    }

    static func leaveCoverFlow() {
        activeCoverFlowCount = max(0, activeCoverFlowCount - 1)
        guard activeCoverFlowCount == 0 else { return }

        // A library flow can present the queue flow full-screen.
        // Delay restoration slightly so the next Cover Flow surface
        // can acquire the landscape lock without a visible rotation flash.
        let work = DispatchWorkItem {
            guard activeCoverFlowCount == 0 else { return }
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
