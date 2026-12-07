import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "build_files/06-brew-bootstrap.sh"
PINNED_COMMIT = "b8443ca5951c6e793802490f83ebfab3c45aa338"


@unittest.skipUnless(shutil.which("zstd"), "Homebrew archive checks require zstd")
class BrewBootstrapTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.archive = self.root / "new-homebrew.tar.zst"
        self.target = self.root / "homebrew.tar.zst"
        self.target.write_bytes(b"inherited archive")

    def make_archive(self, commit=PINNED_COMMIT, head="ref: refs/heads/stable"):
        git = self.root / "home/linuxbrew/.linuxbrew/Homebrew/.git"
        (git / "refs/heads").mkdir(parents=True, exist_ok=True)
        (git / "HEAD").write_text(head + "\n")
        (git / "refs/heads/stable").write_text(commit + "\n")
        subprocess.run(
            ["tar", "--zstd", "-cf", str(self.archive), "-C", str(self.root), "home"],
            check=True,
            capture_output=True,
        )

    def run_stage(self):
        return subprocess.run(
            ["bash", str(SCRIPT), str(self.archive), str(self.target)],
            capture_output=True,
        )

    def test_replaces_only_archive_and_preserves_attributes(self):
        self.make_archive()
        self.target.chmod(0o640)
        os.setxattr(self.target, "user.component", b"homebrew")
        os.setxattr(self.target, "user.update-interval", b"weekly")
        saved_inode = self.root / "inherited-hardlink"
        saved_inode.hardlink_to(self.target)
        prefix = self.root / "home/linuxbrew/.linuxbrew"
        sentinel = prefix / "existing-install"
        sentinel.write_bytes(b"local brew state")
        result = self.run_stage()
        self.assertEqual(result.returncode, 0, result.stderr.decode())
        self.assertEqual(self.target.read_bytes(), self.archive.read_bytes())
        self.assertEqual(self.target.stat().st_mode & 0o777, 0o640)
        self.assertEqual(os.getxattr(self.target, "user.component"), b"homebrew")
        self.assertEqual(os.getxattr(self.target, "user.update-interval"), b"weekly")
        self.assertEqual(saved_inode.read_bytes(), b"inherited archive")
        self.assertEqual(sentinel.read_bytes(), b"local brew state")

    def test_rejects_old_stable_commit(self):
        self.make_archive(commit="f0d978b35cf8803c7f3ac877e051949767470cd1")
        self.assertNotEqual(self.run_stage().returncode, 0)
        self.assertEqual(self.target.read_bytes(), b"inherited archive")

    def test_rejects_correct_commit_if_not_checked_out(self):
        self.make_archive(head="ref: refs/heads/main")
        self.assertNotEqual(self.run_stage().returncode, 0)
        self.assertEqual(self.target.read_bytes(), b"inherited archive")

    def test_rejects_symlink_target(self):
        self.make_archive()
        self.target.unlink()
        old = self.root / "unrelated"
        old.write_bytes(b"don't replace")
        self.target.symlink_to(old)
        self.assertNotEqual(self.run_stage().returncode, 0)
        self.assertEqual(old.read_bytes(), b"don't replace")

    def test_rejects_missing_inherited_archive(self):
        self.make_archive()
        self.target.unlink()
        self.assertNotEqual(self.run_stage().returncode, 0)
        self.assertFalse(self.target.exists())
