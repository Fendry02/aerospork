import Darwin
import notify

/// Is the lock screen's shield window up?
///
/// While it is, apps answer Accessibility as if they had no windows. Neither of the obvious signals
/// comes in time: when the display goes to sleep, macOS raises the shield, and only 70-220 ms later
/// posts `com.apple.screenIsLocked`. The frontmost app can still be the user's, not the lock screen's.
/// A refresh in that gap collected every window.
///
/// loginwindow keeps this state in notifyd, and sets it as it raises the shield. It is read, not
/// observed, so no notification can arrive too late, or be missed and leave a flag stuck. The name is
/// not documented. If macOS drops it, the state reads 0, and the other defences are what is left.
/// See `closedWindowsCache`.
enum LockScreen {
    private static let token: Int32? = {
        var token: Int32 = 0
        let status = notify_register_check("com.apple.sessionagent.shieldWindowIsShowing", &token)
        return status == UInt32(NOTIFY_STATUS_OK) ? token : nil
    }()

    /// Any thread. Read it *after* the Accessibility answer it is there to explain: read before, the
    /// shield can go up in between.
    static var isShowing: Bool {
        guard let token else { return false }
        var state: UInt64 = 0
        return notify_get_state(token, &state) == UInt32(NOTIFY_STATUS_OK) && state != 0
    }
}
