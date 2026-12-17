# EcoGuard

EcoGuard helps manage unused resources through a macOS menu bar app and a Chromium browser extension. You can use either independently. Data stays local; no account or server is required.

## Features

- **Mac app:** observes enrolled background apps, recommends actions, and lets you lower priority or pause an app for **1–30 minutes** using a slider. Every process action requires your confirmation.
- **App protection:** exclude apps from recommendations. Built-in protections cover system apps and common browsers, development tools, communication apps and password managers.
- **Savings dashboard:** compare observed main-process CPU and memory readings before and after approved actions.
- **Browser extension:** automatically unload eligible idle tabs, protect tabs or sites, restore the last EcoGuard-unloaded tab, and manually close unloaded or empty tabs.
- **Local data controls:** export history and reset EcoGuard data separately for the Mac app and extension.

## Build

For the Mac app, use macOS 13+, Apple Command Line Tools with Swift 5.9+, Node.js 20+ with npm, and Python 3. The extension alone needs Node.js 20+ and Python 3. Run commands from the repository root; no `npm install` is needed.

```sh
npm run build
```

This creates `build/EcoGuard.app` and `build/extension/`. To build just one component, use `npm run build:desktop` or `npm run build:extension`.

The Mac build targets your Mac's architecture and uses a local ad hoc signature. Build locally if a transferred app cannot open; this is not a notarized distribution.

## Use the Mac app

```sh
open build/EcoGuard.app
```

Click the **leaf icon in the macOS menu bar**, then choose **Settings…**. Launching EcoGuard does not automatically open a window or show a Dock icon.

1. Open the app you want to observe and click **Refresh apps** in EcoGuard Settings.
2. Check **Enrolled** to allow recommendations. Check **Protected** to exclude an app; protection overrides enrollment. Checkbox changes save immediately.
3. Enable **Monitor enrolled applications**. Set **Recommend after** and click **Save**. The default is 30 minutes; the supported range is 1–1440 minutes.
4. Switch to another app, leaving the enrolled app running in the background. Close EcoGuard Settings, the Savings dashboard and the leaf menu while waiting.

An app qualifies after the inactivity threshold when its main process uses at least **2% of one CPU core or 200 MiB resident memory**. EcoGuard checks roughly every 15 seconds and requires fresh observations. Saving settings, resuming monitoring and returning to an app grant fresh inactivity grace.

### Recommendations and actions

A small panel appears in the **bottom-right corner** without taking focus. It expires after one minute and is not a Notification Center notification. EcoGuard waits 30 minutes before recommending the same app again after presentation or dismissal.

- **Lower priority…** gives other apps preference when CPU time is contested. Restoring normal priority may require relaunching the target.
- **Pause…** offers a slider from **1 to 30 minutes**, in one-minute steps, defaulting to one minute. Review the duration in the confirmation before approving.
- **Show app** brings the existing app forward and requests resume if paused.
- **Protect app** excludes it from future recommendations.

Actions are also available under **leaf menu → Applications → app name**. **Review recommendation…** focuses an active recommendation for keyboard access. Use **Resume all** or the individual controls under **Suspended apps** to resume early. Foreground activation, pausing monitoring and quitting EcoGuard also request resume. An independent watchdog resumes the app at the selected deadline or if EcoGuard exits; recovery waits until wake if the Mac is asleep.

Pausing stops only the main process, retains its memory and may interrupt audio, downloads, syncing or unsaved work. Helpers may keep running. Lower priority does not guarantee lower resource use. Dashboard readings show observed changes, not proven energy or battery savings.

### Test with the disposable workload

```sh
npm run build:workload
open build/EcoGuardWorkload.app
```

Enroll **EcoGuardWorkload**, leave it unprotected, and set **Recommend after** to **1 minute**, then save. Close EcoGuard's windows and menu, switch to another app, and watch the bottom-right corner for about 60–90 seconds. Use this disposable app to try pause and priority actions before enrolling working apps.

The workload exits automatically after 12 minutes; closing its window also quits it. Reopen it if needed. If no panel appears, check monitoring, protection, background status, the inactivity timer and the 30-minute cooldown. Restarting EcoGuard clears its session cooldown and begins a fresh inactivity wait; restarting only the workload does not clear the cooldown.

### Dashboard and local data

Choose **Savings dashboard…** from the leaf menu. Before/after readings normally arrive on subsequent observation intervals; interrupted or unavailable readings stay marked unavailable.

**Export local data…** saves preferences, process samples and action history as JSON. **Reset local data… → Clear history** keeps settings and samples; **Reset all and pause** clears native data and leaves monitoring paused. Neither deletes previous exports or affects the browser extension.

Native state is stored at `~/Library/Application Support/EcoGuard/state.json`. If a local-data warning appears, review it in Settings and export or copy data before resetting.

## Use the browser extension

1. Build with `npm run build:extension`.
2. Open `chrome://extensions` in Chrome 120+, enable **Developer mode**, choose **Load unpacked**, and select `build/extension`.
3. Refresh existing HTTP/HTTPS pages, then open EcoGuard from the extensions menu.
4. Set an inactivity threshold and click **Save**. Standard mode supports 2–1440 minutes; **Aggressive unloading** permits one minute and reduces reuse/grace protections.

Eligible background tabs unload automatically after the threshold and a subsequent scan. Clicking an unloaded tab lets Chrome reload it. Active, pinned, private, edited, media-playing and explicitly protected tabs are excluded; downloads and uncertain safety observations can also block unloading.

- **Pause automatic unloading** stops new automatic unloads for the browser session.
- **Protect this tab** lasts for the session; **Protect this site** persists and covers subdomains. Remove saved rules under **Manage protected sites**.
- **Check background tabs** shows idle times and reasons tabs are being kept.
- **Restore last unloaded tab** selects an existing tab unloaded by EcoGuard; it cannot recover closed tabs.
- **Unloaded and empty tabs** lets you select and close unloaded tabs (including Chrome-unloaded tabs) and empty New Tab or `about:blank` pages across windows. Empty tabs appear without an idle wait, including active or pinned empty tabs. Closing rechecks their empty-page URL and skips tabs that navigate or start loading. Site/tab protection applies to automatic unloading and does not exempt this explicit selection.
- **Check expected restore costs** uses imported measurements and local restore outcomes to avoid unfavorable unload/restore tradeoffs. Sites without calibration retain the normal idle policy.
- **Export history as JSON** opens a save dialog; check Chrome's Downloads page for completion. Reset controls offer separate history, learned-delay and full resets.

Browser restart or extension reload clears pause and per-tab protection. Site rules and saved settings persist. Page safety checks cannot detect every kind of unsaved work or capture session; explicitly protect sensitive sites.

## Update or remove

Before rebuilding the Mac app, choose **Resume all**, then **Quit EcoGuard**. Rebuild and reopen the complete app bundle; keep its watchdog inside it. To remove it, quit and delete `EcoGuard.app`. To remove native data too, delete `~/Library/Application Support/EcoGuard` after quitting.

For extension updates, pause unloading, rebuild, click **Reload** in `chrome://extensions`, and refresh pages. Reload clears the session pause, so pause again if needed. To uninstall, choose **Remove** on that page. The Mac app and extension uninstall independently.

## Development checks

```sh
npm run test:desktop      # Native policy, UI and disposable-process tests
npm run verify:browser   # Extension checks, unit tests and package
npm run test:browser     # Real Chrome tests in a disposable profile
npm run verify           # Full automated test, build and packaging gate
npm run package          # Release ZIPs and checksums under build/
```

Native tests need a macOS login session and permission to change priority on their own disposable workers. Automated tests do not establish live accessibility, multi-display or sleep/wake behavior, or actual energy savings.

## Final report

The LaTeX report starts at `report/main.tex` and follows the supplied CSED404 ACM template. It includes the seven required sections, figures, references and supporting evidence. With Tectonic or a TeX distribution containing `latexmk` installed, compile it with:

```sh
bash report/build.sh
```

The PDF is written to `output/pdf/EcoGuard-Final-Report.pdf`. The source archive at `output/EcoGuard-LaTeX-Source.zip` can also be uploaded to Overleaf.
