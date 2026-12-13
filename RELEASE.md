# Local release verification — chunk 13

Use `npm run verify` on the development Mac for the complete automated gate. It checks extension syntax/assets, browser logic, evaluation imports, packaging regressions, native policy/storage/UI layout, controlled priority/suspension/watchdog recovery and packaged workload lifecycle. Process actions target only disposable children created by the tests. Native CLI checks sample EcoGuard itself and read system network/power observations. The real-Chrome suite and live desktop checks are separate below.

Requirements are macOS 13+, Apple Command Line Tools with Swift 5.9+, Node.js 20+ with npm and Python 3. Builds use installed frameworks and standard libraries, with no dependency downloads. This release targets the architecture of the Mac running the build; it is not a universal binary.

## Release files

`npm run package` builds and audits both release components. Packaging alone does not run the complete test suite; `npm run verify` includes packaging and all automated tests. Generated files stay under the ignored `build/` directory:

| File | Contents |
| --- | --- |
| `EcoGuard.app` | Menu app and its independent resume watchdog |
| `EcoGuard-macos-<architecture>-0.1.0.zip` | The signed menu app, with executable permissions preserved |
| `extension/` | Unpacked production extension |
| `EcoGuard-extension-0.1.2.zip` | Production extension files at the ZIP root |
| `EcoGuard-release-macos-<architecture>.json` | Schema version, component versions, architecture, signing limits, artifact sizes/hashes and packaging checks |
| Each ZIP/manifest plus `.sha256` | SHA-256 checksum sidecar |

The native app and browser extension have independent versions: native **0.1.0**, browser **0.1.2**. The project npm version is **0.1.2**. The package audit compares native CLI status with `Info.plist`, and browser metadata with the actual built manifest.

The release audit rejects missing or extra app files (including workload/test fixtures), unexpected directories, symlinks, wrong executable bits, architecture/version mismatches, stale extension bytes and corrupt or unexpected ZIP contents. The native ZIP contains only `EcoGuard.app/Contents/Info.plist`, the two executables and its code-signature resource file. The workload remains a separate development artifact and is excluded from both release ZIPs. A native rebuild starts from an empty app bundle to prevent old resources surviving updates.

Both app and watchdog signatures are verified before packaging and after extraction with macOS `ditto`. The extracted app's `--status` output must match the built app; this does not start monitoring or the GUI. ZIP entries have fixed timestamps, sorted names and fixed modes, so identical input files produce identical ZIP bytes. Different compiler/SDK versions may produce different native binaries.

The packager writes the release manifest only after all artifact checks pass, removing the previous manifest before auditing. The manifest records packaging checks, not a test-suite pass or a benchmark result. Checksums establish file integrity, not publisher identity. Native signatures are local ad hoc signatures; this is not a notarized distribution release. No system security settings are changed.

On the build Mac, replace the architecture in this example if needed:

```sh
cd build
shasum -a 256 -c EcoGuard-macos-arm64-0.1.0.zip.sha256
shasum -a 256 -c EcoGuard-extension-0.1.2.zip.sha256
shasum -a 256 -c EcoGuard-release-macos-arm64.json.sha256
```

Extract the browser ZIP to a directory before choosing **Load unpacked**. The [installation guide](INSTALL.md) covers loading, first run, updates, exports and independent removal of both components; review the [safety notes](SAFETY.md) before explicit actions. Packaging does not install or launch them.

## Acceptance and measurement limits

Run `npm run test:browser` for real-Chrome functional acceptance in a disposable profile with offline loopback fixtures. Allow roughly four to six minutes. It checks automatic unloading, protected pages, download vetoes, restore/learning, settings, exports, resets and restart behavior. Its current results, production-source fingerprint and browser version are written to `build/browser-acceptance/results.json`. Historical evidence lives in [browser/ACCEPTANCE.md](browser/ACCEPTANCE.md); use the generated report for a fresh run. Native Save/Cancel dialogs remain a separate operator check with `npm run test:browser:picker`.

The [native acceptance record](desktop/ACCEPTANCE.md) lists pending live checks: focus and keyboard/VoiceOver behavior, recommendation placement on multiple displays/Spaces, light/dark/contrast appearance, stale-action confirmations, disposable-workload GUI actions, sleep/wake recovery, export picker, reset and visible storage failures. Offscreen AppKit rendering and disposable-process integration do not complete those checks.

`npm run benchmark:browser -- --smoke` and the short native workload tests verify resource collection only. Full paired savings measurements, battery discharge, steady-state EcoGuard overhead and median restore latency remain unmeasured. See the [evaluation guide](evaluation/README.md) for compatible paired runs, null measurements and optional explicitly modeled energy. No savings figures are asserted by this release gate.

Chunk 14 supplies the [manual acceptance walkthrough](ACCEPTANCE.md) and [completion checklist](COMPLETION.md) alongside installation/removal and safety instructions. Live/manual acceptance stays pending until an operator records actual observations.
