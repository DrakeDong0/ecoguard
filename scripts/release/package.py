"""Audit built products and package a local, ad hoc signed macOS release. No GUI launch."""

import hashlib
import json
import os
from pathlib import Path
import platform
import plistlib
import re
import stat
import subprocess
import tempfile
import zipfile


APP_FILES = {
    'Contents/Info.plist',
    'Contents/MacOS/EcoGuard',
    'Contents/MacOS/EcoGuardWatchdog',
    'Contents/_CodeSignature/CodeResources',
}
APP_EXECUTABLES = {'Contents/MacOS/EcoGuard', 'Contents/MacOS/EcoGuardWatchdog'}
EXTENSION_SUFFIXES = {'.js', '.json', '.html', '.css', '.png'}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def version(value):
    require(isinstance(value, str) and re.fullmatch(r'\d+\.\d+\.\d+(?:\.\d+)?', value),
            'Invalid component release version.')
    return value


def collect_files(directory, allowed, executables=frozenset()):
    """Reject unexpected files, directories and links before reading release bytes."""
    require(stat.S_ISDIR(directory.lstat().st_mode), f'Expected a real directory: {directory}')
    directories = {str(parent) for name in allowed for parent in Path(name).parents
                   if str(parent) != '.'}
    found = {}
    for item in sorted(directory.rglob('*')):
        name = item.relative_to(directory).as_posix()
        mode = item.lstat().st_mode
        if stat.S_ISDIR(mode):
            require(name in directories, f'Unexpected release directory: {name}')
            continue
        require(stat.S_ISREG(mode), f'Release entries must be regular files: {name}')
        require(name in allowed, f'Unexpected release file: {name}')
        require(bool(mode & 0o111) == (name in executables), f'Wrong executable permissions: {name}')
        found[name] = item.read_bytes()
    require(found.keys() == allowed, f'Missing release files: {sorted(allowed - found.keys())}')
    return found


def write_archive(target, files, prefix='', executables=frozenset()):
    with zipfile.ZipFile(target, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
        for name, data in sorted(files.items()):
            entry = zipfile.ZipInfo(prefix + name, (2020, 1, 1, 0, 0, 0))
            entry.create_system = 3
            entry.external_attr = (stat.S_IFREG | (0o755 if name in executables else 0o644)) << 16
            entry.compress_type = zipfile.ZIP_DEFLATED
            archive.writestr(entry, data)


def check_archive(target, files, prefix='', executables=frozenset()):
    with zipfile.ZipFile(target) as archive:
        names = archive.namelist()
        require(len(names) == len(set(names)), 'Duplicate ZIP entries.')
        require(set(names) == {prefix + name for name in files}, 'Unexpected ZIP contents.')
        require(archive.testzip() is None, 'ZIP checksum failure.')
        for name, data in files.items():
            require(archive.read(prefix + name) == data, f'ZIP content mismatch: {name}')
            expected = stat.S_IFREG | (0o755 if name in executables else 0o644)
            require(archive.getinfo(prefix + name).external_attr >> 16 == expected,
                    f'ZIP permissions mismatch: {name}')


def command(*args):
    return subprocess.run([str(arg) for arg in args], check=True, capture_output=True, text=True)


def audit_app(app, architecture):
    files = collect_files(app, APP_FILES, APP_EXECUTABLES)
    info = plistlib.loads(files['Contents/Info.plist'])
    require(info['CFBundleIdentifier'] == 'org.ecoguard.app', 'Wrong app bundle identifier.')
    require(info['CFBundleExecutable'] == 'EcoGuard' and info['CFBundlePackageType'] == 'APPL',
            'Wrong app executable or bundle type.')
    require(info['LSUIElement'] is True and info['LSMinimumSystemVersion'] == '13.0',
            'Wrong menu app platform configuration.')
    version(info['CFBundleShortVersionString'])
    for target in [app, app / 'Contents/MacOS/EcoGuardWatchdog']:
        command('/usr/bin/codesign', '--verify', '--strict', target)
        signature = command('/usr/bin/codesign', '--display', '--verbose=2', target)
        require('Signature=adhoc' in signature.stderr, 'Expected local ad hoc signing.')
    for name in APP_EXECUTABLES:
        require(command('/usr/bin/lipo', '-archs', app / name).stdout.split() == [architecture],
                f'Unexpected architecture: {name}')
    status = json.loads(command(app / 'Contents/MacOS/EcoGuard', '--status').stdout)
    require(status['name'] == 'EcoGuard' and status['version'] == info['CFBundleShortVersionString'],
            'Native status and bundle versions disagree.')
    require(status['suspensionWatchdogAvailable'] is True, 'Packaged watchdog capability missing.')
    require(status['externalDependencies'] == [], 'Unexpected native dependencies.')
    return files, info, status


def artifact(file, component):
    return {'component': component, 'file': file.name, 'bytes': file.stat().st_size,
            'sha256': hashlib.sha256(file.read_bytes()).hexdigest()}


def checksum(file):
    digest = hashlib.sha256(file.read_bytes()).hexdigest()
    file.with_name(file.name + '.sha256').write_text(f'{digest}  {file.name}\n')


def package(root):
    require(platform.system() == 'Darwin', 'Native release packaging requires macOS.')
    architecture = platform.machine()
    require(architecture in {'arm64', 'x86_64'}, 'Unsupported build architecture.')
    build = root / 'build'
    # Invalidate a previous release manifest first; a failed audit must not leave a current marker.
    manifest_path = build / f'EcoGuard-release-macos-{architecture}.json'
    manifest_path.unlink(missing_ok=True)
    manifest_path.with_name(manifest_path.name + '.sha256').unlink(missing_ok=True)
    app_files, info, status = audit_app(build / 'EcoGuard.app', architecture)
    native_version = info['CFBundleShortVersionString']

    extension_source = root / 'extension'
    allowed = {item.name for item in extension_source.iterdir() if item.suffix in EXTENSION_SUFFIXES}
    # Source tests and icon.svg are intentionally excluded from the production extension.
    source_files = {name: (extension_source / name).read_bytes() for name in allowed}
    extension_files = collect_files(build / 'extension', allowed)
    require(extension_files == source_files, 'Built extension differs from production source; rebuild first.')
    extension = json.loads(extension_files['manifest.json'])
    extension_version = version(extension['version'])
    browser_archive = build / f'EcoGuard-extension-{extension_version}.zip'
    check_archive(browser_archive, extension_files)
    require(browser_archive.with_name(browser_archive.name + '.sha256').read_text() ==
            f'{hashlib.sha256(browser_archive.read_bytes()).hexdigest()}  {browser_archive.name}\n',
            'Extension checksum mismatch.')

    app_archive = build / f'EcoGuard-macos-{architecture}-{native_version}.zip'
    # Stage and audit the actual extracted ZIP before replacing a previous native archive.
    with tempfile.TemporaryDirectory(prefix='.ecoguard-release-', dir=build) as temporary:
        temporary = Path(temporary)
        staged = temporary / app_archive.name
        write_archive(staged, app_files, 'EcoGuard.app/', APP_EXECUTABLES)
        check_archive(staged, app_files, 'EcoGuard.app/', APP_EXECUTABLES)
        extracted = temporary / 'extracted'
        command('/usr/bin/ditto', '-x', '-k', staged, extracted)
        extracted_files, extracted_info, extracted_status = audit_app(extracted / 'EcoGuard.app', architecture)
        require((extracted_files, extracted_info, extracted_status) == (app_files, info, status),
                'Extracted app differs from the built app.')
        os.replace(staged, app_archive)
    checksum(app_archive)

    manifest = {
        'schemaVersion': 1,
        'distribution': 'local-development',
        'platform': 'macos', 'architecture': architecture,
        'native': {'version': native_version, 'minimumMacOS': info['LSMinimumSystemVersion'],
                   'bundleIdentifier': info['CFBundleIdentifier'], 'signature': 'ad-hoc', 'notarized': False},
        'browser': {'version': extension_version, 'minimumChrome': extension['minimum_chrome_version']},
        'artifacts': [artifact(app_archive, 'native'), artifact(browser_archive, 'browser')],
        'checks': ['exact production contents', 'ZIP bytes and executable permissions',
                   'extension source and checksum match', 'native architecture and version match',
                   'built and extracted app/watchdog signatures', 'extracted native CLI status'],
        'limitations': ['Packaging does not run the complete test suite; use npm run verify.',
                        'Native live GUI, accessibility, focus, picker and sleep/wake checks remain separate.',
                        'No resource-savings, battery-life, overhead or restore-latency targets are established.',
                        'Ad hoc signing is for local development, not notarized distribution.'],
    }
    manifest_path.write_text(json.dumps(manifest, indent=2) + '\n')
    checksum(manifest_path)
    print(f'Checked local release: {manifest_path}\nNative archive: {app_archive}\nBrowser archive: {browser_archive}')


if __name__ == '__main__':
    try:
        package(Path(__file__).resolve().parents[2])
    except (ValueError, OSError, KeyError, subprocess.CalledProcessError, zipfile.BadZipFile) as error:
        raise SystemExit(f'Release packaging failed: {error}') from error
