# EcoGuard safety and data notes

EcoGuard automatically unloads eligible browser tabs and recommends native actions. Native priority changes and suspension require explicit user action against an enrolled app. Automatic behavior never closes tabs or quits apps. The popup's manual close controls do close their selected tabs.

## Browser work

Unloading retains a tab and its URL; selecting it triggers Chrome's normal reload. Reloading is not a backup of unsaved page state. Save work and explicitly protect sensitive sites. Active, pinned, private, audible, edited, media-playing and uncertain pages remain protected by eligibility checks. A busy or unreadable download state vetoes automatic unloading globally.

Page inspection reads safety flags and interaction timestamps, not typed text or field values. It cannot prove that every page is safe: closed shadow trees, unattached capture/WebRTC streams and proprietary page state have blind spots. An embedded frame alone is not a blanket protection rule; top-level inspection does not read embedded documents. Missing/stale/failed observations reject unloading. Refresh existing pages after installation/reload to establish tracking from document start.

**Clear edit protection** clears an edit flag after confirmation; it does not save your work. New edits protect again. Aggressive mode shortens interaction grace to thirty seconds, omits frequent-use and learned-delay exemptions and allows up to ten unload attempts per scan, while retaining the independent safety checks. Standard mode allows two attempts per scan.

**Close unloaded tabs** includes Chrome-discarded tabs across windows and closes without a second confirmation. Active/pinned/private or restored tabs are skipped at live checks, but automatic site/tab exceptions do not exempt this explicit close selection. **Close empty tab** separately closes eligible idle blank/new tabs only when clicked. Chrome offers no atomic conditional discard/remove; a state change after the final check can race with the action.

Browser pause and per-tab protections are session-scoped. Browser restart or extension reload clears them and grants fresh observation grace; persistent site rules survive. Full reset pauses only for the current browser session.

## Native actions and recovery

Enrollment is opt-in and defaults to empty. Explicit protection, system/critical-tool protection, current-user ownership, process identity, foreground status, inactivity and fresh resource evidence are checked again before actions. The policy's built-in application families are conservative and not an exhaustive classifier of every third-party app.

macOS cannot reliably establish whether arbitrary apps have unsaved work, audio, downloads or synchronization. Only exercise acceptance actions on the supplied disposable workload. **Lower priority…** changes niceness to at least 10; restoring normal priority may require relaunching the target. **Pause for 60 seconds…** stops only its main process and retains RSS. Helpers and children are outside the action/measurement scope. Stopping the main process can interrupt otherwise active work, so each suspension needs confirmation.

The independent watchdog must be ready and armed before it stops a target. It owns stop/resume and attempts recovery on its sixty-second continuous deadline, controller loss and TERM/INT/HUP. Foreground activation, pause monitoring, protection, unenrollment, settings/session changes, storage failure and normal quit request early recovery. Use **Resume all** or individual resume; **Show app** requests recovery before activation.

Recovery cannot execute while the Mac sleeps; the deadline is evaluated after wake. Killing both controller and watchdog, kernel-wide failure and the narrow final PID-based syscall race remain outside the guarantee. Process identity checks narrow reuse races but cannot make conventional signals atomic. Do not delete or replace a running app's watchdog. Before update/removal, request resume, verify the disposable target responds and quit normally. A priority change is not undone by resume.

## Local data and permissions

| Component | Retained data | Lifetime and removal |
| --- | --- | --- |
| Browser local storage | Settings, protected hostnames, newest 100 learned hosts, newest 500 metadata-only history events, up to 100 imported cost profiles and newest 500 unload outcomes (hostname, idle duration, unloaded duration, outcome and optional reload completion latency) | Survives browser restart; learning reset clears delays/profiles/outcomes, full reset or extension removal clears its local data |
| Browser session/page state | Exact URLs for navigation matching, activity, tab protections, pause and confirmed unload records; in-page sticky edit flags | Session state clears on browser restart/extension reload; full new documents start fresh page tracking |
| Native state | Preferences/rules, process identities including executable paths, newest 1000 main-process samples, newest 1000 events and newest 200 before/after action comparisons | Private atomic `~/Library/Application Support/EcoGuard/state.json`; Clear history also removes comparisons; full reset clears content and pauses, deletion after quit removes the directory |
| Requested exports and evaluation reports | Component snapshots or raw fixture measurements; summaries include source paths/hashes | Separate files; reset/uninstall does not delete them |

No telemetry, cloud sync, account or production network service is included. Browser `storage`, `tabs`, `alarms`, `downloads` and HTTP/HTTPS content-script access support local safety and scheduling; they are broader than the exported metadata. Histories omit full page URLs/titles, but session state needs exact URLs. Native exports include filesystem paths and bundle identifiers. Review exports before sharing.

Native storage rejects corrupt, oversized, public or symlinked state and starts paused with a warning. Loading preserves rejected-file evidence; explicitly resuming/resetting can replace it. Write failure pauses monitoring, and recovery remains independent of saving history. Browser storage failures stop the operation; an interrupted full reset is retried within the same browser session. Cancellation or export failure does not erase history.

## What measurements establish

CPU is percent of one core and can exceed 100%; RSS is resident memory, not promised memory savings. Native CPU/RSS cover one main process. Network counters and power/battery readings are system observations, not per-app attribution. Browser summed process RSS can double-count shared pages, and loopback fixture bytes are separate from physical-interface traffic. Unavailable readings stay null.

Automated tests, smoke collection and packaging establish their tested behavior only. Savings, battery improvement, EcoGuard's steady-state overhead and a median restore time below two seconds remain unmeasured. Optional CPU-coefficient energy conversion is explicitly modeled, never measured energy. See [evaluation/README.md](evaluation/README.md) for the paired protocol and [COMPLETION.md](COMPLETION.md) for outstanding evidence.
