# Install, run and remove EcoGuard

EcoGuard has two independent components: a Chromium extension and a macOS menu bar app. You can use either alone. They keep separate preferences and histories and have no native messaging bridge, account or server. Read [SAFETY.md](SAFETY.md) before enrolling an app or changing browser protection.

## Build on your Mac

Use macOS 13 or later, Apple Command Line Tools with Swift 5.9 or later, Node.js 20 or later with npm, and Python 3. Run commands from this repository's root. No `npm install` is needed.

```sh
npm run verify
```

This runs automated tests, builds/signs the menu app and disposable workload, and audits release archives. Process-action tests use only their own disposable children. The browser fixture tests bind a loopback server; native tests require a macOS login session and permission to lower their own workers' priority. A restrictive development sandbox may block those checks. Retain the failure log and rerun in an environment permitting them; a blocked run is not a pass.

For the standalone extension, use `npm run verify:browser` instead. For builds without the full test gate, use `npm run build`; `npm run package` also produces audited ZIPs/checksums. See [RELEASE.md](RELEASE.md) for exact artifacts and integrity checks. Native output targets the build Mac's architecture and uses local ad hoc signatures. It is intended for that development Mac; wider signed/notarized distribution is outside this handoff. Build locally if a transferred app cannot be opened. No security-setting changes are needed by the build.

## Load the browser extension

1. Open `chrome://extensions` in Chrome 120 or later, enable **Developer mode**, click **Load unpacked**, and select this repository's `build/extension` directory. If using the release ZIP, extract it to a stable directory and select that extracted directory instead. Keep the directory in place.
2. Open EcoGuard from Chrome's extension menu. Review its requested `storage`, `tabs`, `alarms`, `downloads` and HTTP/HTTPS content-script access. These support local settings, safety observations and automatic unloading.
3. Refresh existing HTTP/HTTPS pages so observation starts in their new documents. Missing page receivers protect a tab rather than permit unloading.
4. Keep the default 30-minute threshold initially. **Save** applies threshold/mode edits. Standard mode permits 2–1440 minutes; aggressive mode permits 1–1440 minutes and reduces reuse/grace protections. Use the standard mode for the acceptance walkthrough.
5. Select **Pause automatic unloading** to stop new automatic unloads, and **Resume automatic unloading** to restart. Pause and per-tab exceptions clear on browser restart or extension reload. Persistent site protections survive both.
6. **Protect this tab** protects the current tab for this session; **Protect this site** saves a hostname/subdomain rule. **Check background tabs** explains idle time and blocking reasons without unloading anything.
7. Selecting an unloaded tab lets Chrome reload it. **Restore last unloaded tab** selects the latest available tab confirmed unloaded by EcoGuard. Neither control recovers a closed tab.
8. **Export history as JSON** opens Chrome's save dialog. Check Chrome's Downloads page for completion; the popup's started message is not confirmation of a saved file. Reset controls explain their individual scope and require confirmation. Full reset leaves unloading paused for the current browser session.

**Close unloaded tabs** immediately closes its displayed selection after live checks, including tabs unloaded by Chrome itself. Automatic protection rules do not exempt that explicit selection. Use it only on tabs you intend to close. **Close empty tab** is also manual. See the [browser guide](browser/README.md) for diagnostics, aggressive mode, blank tabs and reset details.

## Start the menu app

```sh
open build/EcoGuard.app
```

A leaf appears in the macOS menu bar; there is no persistent dashboard. Keep the complete app bundle, including `Contents/MacOS/EcoGuardWatchdog`, together. Run only one copy of the menu app. No login item, privileged helper or persistent service is installed; reopen the app after logging in when desired.

1. Open **Settings…** from the leaf menu. Enrollment starts empty, so the app initially recommends no targets. **Refresh apps** takes a snapshot even while monitoring is paused.
2. For a first exercise, build/open only the disposable [EcoGuard Workload](desktop/WORKLOADS.md). Enroll that app with its **Enrolled** checkbox. Keep working apps unenrolled. **Protected** overrides enrollment; built-in protection cannot be removed.
3. Set **Recommend after** to 1 minute and click **Save** for the disposable exercise, then put the workload in the background and close Settings. Fresh observation grace starts after enrollment/settings/focus changes. The fifteen-second observations require known background status and fresh evidence of at least 2% of one CPU core or 200 MiB main-process RSS. Missing evidence can delay or prevent a recommendation.
4. A corner recommendation offers explicit actions. **Review recommendation…** makes a visible panel keyboard reachable; Escape dismisses it. Presentation has a one-minute global spacing and a thirty-minute per-app cooldown. If the panel expired, use the eligible workload's submenu under **Applications** to review actions.
5. Try **Cancel** first on **Lower priority…** and **Pause for 60 seconds…**. Only confirm against the disposable workload. Lower priority may require relaunching that workload to restore normal priority. Suspension retains memory and can interrupt work; the independent watchdog bounds it to sixty seconds of continuous time, with recovery after wake if the Mac was asleep.
6. **Resume all**, individual resume under **Suspended apps**, foreground activation and **Show app** request suspension recovery. **Pause monitoring** stops recommendations and requests recovery; **Resume monitoring** grants fresh inactivity grace. Native pause persists across app restarts.
7. **Export local data…** saves a native JSON snapshot through a save picker. It includes preferences, bundle IDs, executable paths, main-process samples and action history. **Reset local data…** offers **Clear history** or **Reset all and pause**, both requesting lease recovery first. Full reset clears native rules/samples/events and remains paused across restart. Browser data and existing export files are independent.

For a check without starting the GUI or monitoring:

```sh
build/EcoGuard.app/Contents/MacOS/EcoGuard --status
build/EcoGuard.app/Contents/MacOS/EcoGuard --sample
```

The second command samples itself and system network/power observations; it does not control processes or save data. There is no CLI process-action mode.

## Update and troubleshoot

Before rebuilding/replacing the native app, choose **Resume all**, verify the disposable target responds, then **Quit EcoGuard**. Build the new complete bundle and reopen it. Native data remains in `~/Library/Application Support/EcoGuard/state.json`; an update is not a data reset. Export first if retaining an old state matters.

Before rebuilding/replacing the loaded extension directory, save browser work and pause unloading. After updating, click **Reload** in `chrome://extensions`, refresh HTTP/HTTPS pages and reopen the popup. Reload clears the browser session's pause and tab protections; pause again if needed. Site rules, settings and history remain local.

If the popup cannot connect, inspect its service-worker errors in `chrome://extensions`, reload and refresh disposable pages. If unloading does not occur, check **Check background tabs**, pause, threshold, protections, downloads and page safety. Alarm scheduling is approximate and active tabs in every window stay protected.

If no native recommendation appears, check monitoring, enrollment, explicit/built-in protection, background status, fresh grace, resource evidence and cooldown. Close Settings and the menu to permit routine panel presentation. If local data is rejected or cannot be saved, review the visible Settings warning. Loading rejected state preserves the file and pauses monitoring; export/copy evidence before explicitly resuming or resetting, which replaces it with safe state. A missing watchdog prevents suspension; rebuild the complete bundle. Do not treat a failed action as a success.

## Remove and clean up

1. Export any browser/native history you wish to keep.
2. In the native menu, choose **Resume all** and verify any disposable paused app responds. Choose **Quit EcoGuard** before deleting its app bundle or local files. A prior priority change is separate from suspension; relaunch that target through its normal UI if needed.
3. Delete `EcoGuard.app` from wherever you kept it. To remove native preferences/history/samples too, use Finder **Go → Go to Folder…**, enter `~/Library/Application Support/EcoGuard`, and move only that EcoGuard directory to Trash after quitting. Keeping the directory preserves preferences for a later install.
4. In `chrome://extensions`, choose EcoGuard's **Remove**. Select previously unloaded tabs if you want Chrome to reload them. Removing the extension does not uninstall the menu app, and removing the menu app does not remove the extension.
5. Close disposable fixture tabs, stop `npm run fixtures:browser` with Ctrl+C, quit the workload, and remove its saved enrollment rule if retaining EcoGuard. Delete unwanted workload reports, exports, extracted packages and generated build files separately. Exports are not removed by reset/uninstall. Keep raw evaluation evidence that you intend to report.

Use the [manual acceptance walkthrough](ACCEPTANCE.md) to record actual installation/UI observations. The [completion checklist](COMPLETION.md) separates implemented deliverables from pending acceptance and measurements.
