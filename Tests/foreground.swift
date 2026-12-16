// Watch genuine app activation (including a quick raise/restore) during LIVE_AX.
import AppKit
let workspace = NSWorkspace.shared
func check(_ app: NSRunningApplication?) {
    if app?.bundleIdentifier == "com.apple.Safari" {
        print("Safari activated")
        fflush(stdout)
    }
}
let observer = workspace.notificationCenter.addObserver(
    forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
) { note in
    check(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
}
check(workspace.frontmostApplication)
print("watching")
fflush(stdout)
RunLoop.main.run()
