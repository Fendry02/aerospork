import AppKit
import Common

/// One element's notifications on its app's observer. Active as long as you keep this class in memory.
class AxSubscription {
    let obs: AXObserver
    let ax: AXUIElement
    let axThreadToken: AxAppThreadToken = axTaskLocalAppThreadToken ?? dieT("axTaskLocalAppThreadToken is not initialized")
    var notifKeys: Set<String> = []

    private init(obs: AXObserver, ax: AXUIElement) {
        axThreadToken.checkEquals(axTaskLocalAppThreadToken)
        self.obs = obs
        self.ax = ax
    }

    /// All of `keys`, or nil. Partly subscribed, `deinit` takes back what did succeed. `onError` hears
    /// every failed attempt, including one that `addAxNotification` recovered from.
    static func subscribe(_ obs: AXObserver, _ ax: AXUIElement, _ keys: [String], onError: (AXError) -> Void = { _ in }) -> AxSubscription? {
        let subscription = AxSubscription(obs: obs, ax: ax)
        for key in keys {
            let isAdded = addAxNotification(
                add: { AXObserverAddNotification(obs, ax, key as CFString, nil) },
                remove: { AXObserverRemoveNotification(obs, ax, key as CFString) },
                onError: onError,
            )
            if !isAdded { return nil }
            subscription.notifKeys.insert(key)
        }
        return subscription
    }

    deinit {
        axThreadToken.checkEquals(axTaskLocalAppThreadToken)
        for notifKey in notifKeys {
            AXObserverRemoveNotification(obs, ax, notifKey as CFString)
        }
    }
}

/// Adds one notification, taking over a registration the observer already has for it.
///
/// `deinit` cannot tell whether its removals worked, and the observer lives as long as the app does. So
/// a registration can outlive its `AxSubscription`, and adding it again fails with
/// `.notificationAlreadyRegistered`. Treated as a failure, that refuses the same live window on every
/// refresh, for as long as AeroSpork runs. That is the likely reason windows lost to a lock never came
/// back; `WindowLossDiagnostics` records the error if it happens again. The callback and its context
/// are the same for every subscription, so a registration left over is as good as a new one.
func addAxNotification(add: () -> AXError, remove: () -> AXError, onError: (AXError) -> Void) -> Bool {
    let first = add()
    if first == .success { return true }
    onError(first)
    guard first == .notificationAlreadyRegistered else { return false }
    _ = remove()
    let second = add()
    if second == .success || second == .notificationAlreadyRegistered { return true }
    onError(second)
    return false
}

/// The one callback of every app's one observer.
func axNotified(_ obs: AXObserver, ax: AXUIElement, notif: CFString, data: UnsafeMutableRawPointer?) {
    switch notif as String {
        case kAXMovedNotification: movedObs(obs, ax: ax, notif: notif, data: data)
        case kAXResizedNotification: resizedObs(obs, ax: ax, notif: notif, data: data)
        default: refreshObs(obs, ax: ax, notif: notif, data: data)
    }
}
