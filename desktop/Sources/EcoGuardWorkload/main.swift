import AppKit
import Darwin
import EcoGuardWorkloadSupport

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments == ["--help"] { print(WorkloadConfiguration.usage); exit(0) }
let configuration: WorkloadConfiguration
do { configuration = try WorkloadConfiguration(arguments: arguments) }
catch { fputs("\(error)\n\(WorkloadConfiguration.usage)\n", stderr); exit(2) }

final class WorkloadDelegate: NSObject, NSApplicationDelegate {
    var session: WorkloadSession?
    var window: NSWindow?
    var timer: Timer?
    var signals: [DispatchSourceSignal] = []
    var exitCode: Int32 = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            session = try WorkloadSession(configuration: configuration)
            if !configuration.headless { showWindow() }
            for value in [SIGINT, SIGTERM] {
                signal(value, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: value, queue: .main)
                source.setEventHandler { [weak self] in self?.stop(reason: value == SIGINT ? "sigint" : "sigterm") }
                source.resume(); signals.append(source)
            }
            // A separate deadline ensures long sample intervals do not extend a run.
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(configuration.durationSeconds)) { [weak self] in
                self?.stop(reason: "duration")
            }
            timer = Timer.scheduledTimer(withTimeInterval: Double(configuration.sampleMilliseconds) / 1000,
                repeats: true) { [weak self] _ in
                do { try self?.session?.checkpoint() }
                catch { self?.fail(error) }
            }
            print("Disposable workload PID \(getpid()); report: \(configuration.output.path)")
            fflush(stdout)
        } catch { fail(error) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        do { try session?.finish(reason: "quit") } catch { fputs("Report failed: \(error)\n", stderr); exit(1) }
    }
    func stop(reason: String) {
        timer?.invalidate()
        do { try session?.finish(reason: reason) } catch { fputs("Report failed: \(error)\n", stderr); exitCode = 1 }
        if exitCode != 0 { exit(exitCode) }
        NSApplication.shared.terminate(nil)
    }
    func fail(_ error: Error) {
        fputs("Workload failed: \(error)\n", stderr); exitCode = 1
        stop(reason: "error")
    }
    func showWindow() {
        let menu = NSMenu(), appMenu = NSMenu(), item = NSMenuItem()
        menu.addItem(item); item.submenu = appMenu
        appMenu.addItem(withTitle: "Quit EcoGuard Workload", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSApplication.shared.mainMenu = menu
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 260),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        panel.title = "EcoGuard Disposable Workload"
        let label = NSTextField(wrappingLabelWithString: """
        Disposable test data — safe to enroll in EcoGuard.

        \(configuration.memoryMiB) MiB touched allocation; \(configuration.cpuMilliseconds) ms CPU every \(configuration.intervalMilliseconds) ms.
        Exits after \(configuration.durationSeconds) seconds of awake runtime. Quit or close this window to finish early.

        Put this app in the background for inactivity checks. Suspension retains memory. Priority changes may require relaunching.

        Raw report: \(configuration.output.path)
        """)
        label.frame = NSRect(x: 20, y: 20, width: 520, height: 220)
        label.isSelectable = true
        panel.contentView?.addSubview(label)
        panel.center(); panel.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
        window = panel
    }
}

let app = NSApplication.shared
app.setActivationPolicy(configuration.headless ? .prohibited : .regular)
let delegate = WorkloadDelegate()
app.delegate = delegate
app.run()
exit(delegate.exitCode)
