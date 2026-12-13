import importlib.util
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile


spec = importlib.util.spec_from_file_location('release_package', Path(__file__).with_name('package.py'))
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)


class ReleaseTests(unittest.TestCase):
    def test_archive_reproducibility_contents_and_executable_permissions(self):
        with tempfile.TemporaryDirectory() as directory:
            first, second = (Path(directory) / name for name in ['first.zip', 'second.zip'])
            files = {'Contents/MacOS/EcoGuard': b'program', 'Contents/Info.plist': b'plist'}
            executables = {'Contents/MacOS/EcoGuard'}
            release.write_archive(first, files, 'EcoGuard.app/', executables)
            release.write_archive(second, dict(reversed(list(files.items()))), 'EcoGuard.app/', executables)
            self.assertEqual(first.read_bytes(), second.read_bytes())
            release.check_archive(first, files, 'EcoGuard.app/', executables)
            # Data, names and permissions must all match, not merely the ZIP's CRCs.
            for changed, prefix, modes in [
                ({**files, 'Contents/Info.plist': b'changed'}, 'EcoGuard.app/', executables),
                (files, '', executables),
                (files, 'EcoGuard.app/', set()),
            ]:
                with self.assertRaises(ValueError):
                    release.check_archive(first, changed, prefix, modes)

    def test_release_tree_rejects_stale_workloads_missing_files_symlinks_and_wrong_modes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            binary = root / 'Contents/MacOS/EcoGuard'
            binary.parent.mkdir(parents=True)
            binary.write_bytes(b'program')
            binary.chmod(0o755)
            allowed = {'Contents/MacOS/EcoGuard'}
            self.assertEqual(release.collect_files(root, allowed, allowed), {binary.relative_to(root).as_posix(): b'program'})
            stale = root / 'Contents/MacOS/EcoGuardWorkload'
            stale.write_bytes(b'fixture')
            with self.assertRaisesRegex(ValueError, 'Unexpected release file'):
                release.collect_files(root, allowed, allowed)
            stale.unlink()
            stale.mkdir()
            with self.assertRaisesRegex(ValueError, 'Unexpected release directory'):
                release.collect_files(root, allowed, allowed)
            stale.rmdir()
            binary.chmod(0o644)
            with self.assertRaisesRegex(ValueError, 'permissions'):
                release.collect_files(root, allowed, allowed)
            binary.unlink()
            with self.assertRaisesRegex(ValueError, 'Missing release files'):
                release.collect_files(root, allowed, allowed)
            binary.symlink_to(__file__)
            with self.assertRaisesRegex(ValueError, 'regular files'):
                release.collect_files(root, allowed, allowed)
            binary.unlink()
            link = root / 'link'
            link.symlink_to(binary.parent, target_is_directory=True)
            with self.assertRaisesRegex(ValueError, 'regular files'):
                release.collect_files(root, allowed, allowed)

    def test_archives_reject_unexpected_traversal_and_duplicate_entries(self):
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / 'bad.zip'
            for name in ['test-fixture', '../outside']:
                release.write_archive(archive, {'manifest.json': b'{}', name: b'unexpected'})
                with self.assertRaisesRegex(ValueError, 'Unexpected ZIP contents'):
                    release.check_archive(archive, {'manifest.json': b'{}'})
            with zipfile.ZipFile(archive, 'w') as output:
                output.writestr('manifest.json', b'{}')
                with self.assertWarns(UserWarning):
                    output.writestr('manifest.json', b'{}')
            with self.assertRaisesRegex(ValueError, 'Duplicate'):
                release.check_archive(archive, {'manifest.json': b'{}'})

    def test_release_versions_and_checksum_detect_modified_artifacts(self):
        for value in ['../escape', '', '1.2', '1.2.3-beta', None]:
            with self.assertRaises(ValueError):
                release.version(value)
        self.assertEqual(release.version('0.1.0'), '0.1.0')
        with tempfile.TemporaryDirectory() as directory:
            artifact = Path(directory) / 'release.zip'
            artifact.write_bytes(b'original')
            original = release.artifact(artifact, 'native')
            release.checksum(artifact)
            self.assertEqual(artifact.with_name('release.zip.sha256').read_text(),
                             f'{original["sha256"]}  release.zip\n')
            artifact.write_bytes(b'changed')
            self.assertNotEqual(release.artifact(artifact, 'native')['sha256'], original['sha256'])

    def test_failed_package_audit_removes_previous_manifest_and_preserves_prior_archive(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            build = root / 'build'
            build.mkdir()
            marker = build / 'EcoGuard-release-macos-arm64.json'
            sidecar = marker.with_name(marker.name + '.sha256')
            previous = build / 'EcoGuard-macos-arm64-0.1.0.zip'
            previous.write_bytes(b'previous release')
            marker.write_text('previous manifest')
            sidecar.write_text('previous checksum')
            with patch.object(release.platform, 'system', return_value='Darwin'), \
                    patch.object(release.platform, 'machine', return_value='arm64'):
                # A missing app/watchdog must fail before emitting a release marker.
                with self.assertRaises(FileNotFoundError):
                    release.package(root)
            self.assertFalse(marker.exists())
            self.assertFalse(sidecar.exists())
            self.assertEqual(previous.read_bytes(), b'previous release')

    def test_package_rejects_stale_extension_and_invalid_checksum_before_replacing_release(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            source = root / 'extension'
            built = root / 'build/extension'
            source.mkdir()
            built.mkdir(parents=True)
            manifest = b'{"version":"0.1.2","minimum_chrome_version":"120"}'
            (source / 'manifest.json').write_bytes(manifest)
            (built / 'manifest.json').write_bytes(b'{"version":"0.1.1"}')
            native = ({}, {'CFBundleShortVersionString': '0.1.0'}, {})
            with patch.object(release.platform, 'system', return_value='Darwin'), \
                    patch.object(release.platform, 'machine', return_value='arm64'), \
                    patch.object(release, 'audit_app', return_value=native):
                with self.assertRaisesRegex(ValueError, 'differs from production source'):
                    release.package(root)
                (built / 'manifest.json').write_bytes(manifest)
                archive = root / 'build/EcoGuard-extension-0.1.2.zip'
                release.write_archive(archive, {'manifest.json': manifest})
                archive.with_name(archive.name + '.sha256').write_text('invalid checksum')
                with self.assertRaisesRegex(ValueError, 'Extension checksum mismatch'):
                    release.package(root)
            self.assertFalse((root / 'build/EcoGuard-release-macos-arm64.json').exists())


if __name__ == '__main__':
    unittest.main()
