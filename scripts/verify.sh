#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
npm run check
npm test
npm run test:evaluation
npm run test:release
npm run test:desktop
npm run package
npm run test:workload
python3 - "$ROOT" <<'PY'
import json
from pathlib import Path
import subprocess
import sys

root = Path(sys.argv[1])
binary = root / 'build/EcoGuard.app/Contents/MacOS/EcoGuard'
result = subprocess.run([str(binary), '--status'], check=True, capture_output=True, text=True)
status = json.loads(result.stdout)
assert status['version'] == '0.1.0'
assert status['automaticCleanupAvailable'] is False
assert status['processActionsAvailable'] is True
assert status['processActionControlsAvailable'] is True
assert status['recommendationsAvailable'] is True
assert status['settingsControlsAvailable'] is True
assert status['dataControlsAvailable'] is True
assert status['suspensionWatchdogAvailable'] is True
assert (binary.parent / 'EcoGuardWatchdog').is_file()
assert status['resourceSamplingAvailable'] is True
assert status['periodicMonitoringAvailable'] is True
assert status['inactivityPolicyAvailable'] is True
assert status['localStorageAvailable'] is True
assert status['externalDependencies'] == []
assert subprocess.run([str(binary), '--invalid'], capture_output=True).returncode == 2
sampled = subprocess.run([str(binary), '--sample'], check=True, capture_output=True, text=True)
report = json.loads(sampled.stdout)
assert report['schemaVersion'] == 1
first, second = report['processSamples']
assert first['identity'] == second['identity']
assert first['identity']['pid'] > 1
assert first['identity']['startSeconds'] > 0
assert first['identity']['executablePath'] == str(binary)
assert first['bundleIdentifier'] == 'org.ecoguard.app'
assert first['residentBytes'] > 0 and second['residentBytes'] > 0
assert first['cpuPercentOfOneCore'] is None
assert second['cpuPercentOfOneCore'] is not None and second['cpuPercentOfOneCore'] >= 0
assert second['monotonicNanoseconds'] > first['monotonicNanoseconds']
assert second['cumulativeCPUSeconds'] >= first['cumulativeCPUSeconds'] >= 0
for sample in report['systemSamples']:
    power = sample['power']
    assert power['batteryPercent'] is None or 0 <= power['batteryPercent'] <= 100
    assert power['powerSource'] in (None, 'ac', 'battery', 'ups')
    assert power['isCharging'] in (None, True, False)
    network = sample['network']
    if network is not None:
        assert network['interfaces']
        assert network['receivedBytes'] == sum(i['receivedBytes'] for i in network['interfaces'])
        assert network['sentBytes'] == sum(i['sentBytes'] for i in network['interfaces'])
    else:
        assert sample['networkUnavailableReason']
for arguments in (['--sample', '0'], ['--sample', '-1'], ['--sample', '1'],
                  ['--sample', 'invalid'], ['--sample', '2147483648'], ['--sample', '2', '3']):
    assert subprocess.run([str(binary), *arguments], capture_output=True).returncode == 2
assert (root / 'build/extension/manifest.json').is_file()
assert not (root / 'build/extension/tests').exists()
print('Native CLI, live self/system sampling and both packaged build outputs verified.')
PY
git diff --check
git check-ignore docs/EcoGuard_Design.md build/EcoGuard.app/Contents/Info.plist build/extension/manifest.json
