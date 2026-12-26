import AppKit

/// When a new build is put in place of this one (by build_app.sh or by an update
/// installed from GitHub), Usage restarts itself into it, so an update needs no
/// one at the Mac. Checks the installed program every 20 seconds; restarts once a
/// change has held for one check, so a copy still being written is never opened.
final class UpdateWatcher {
    static let shared = UpdateWatcher()
    private var timer: Timer?
    private var launchedStamp: Date?
    private var pendingStamp: Date?

    private var stamp: Date? {
        guard let url = Bundle.main.executableURL else { return nil }
        return (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    func start() {
        launchedStamp = stamp
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.check() }
    }

    private func check() {
        guard let now = stamp, now != launchedStamp else { pendingStamp = nil; return }
        guard now == pendingStamp else { pendingStamp = now; return }   // wait one check
        timer?.invalidate()
        let path = Bundle.main.bundlePath
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = ["-c", "sleep 2; /usr/bin/open -g \"$0\"", path]
        try? relaunch.run()
        NSApplication.shared.terminate(nil)
    }
}
