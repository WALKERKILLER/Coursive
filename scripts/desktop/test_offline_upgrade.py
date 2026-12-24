import sys
import tempfile
import unittest
from pathlib import Path

import offline_upgrade as upgrade


class RollbackTest(unittest.TestCase):
    def test_rollback_recreates_only_the_replaced_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            old, new = base / "old", base / "new"
            for d in (old, new):
                d.mkdir()
                (d / "unchanged").write_text("common")
                (d / "changed").write_text(d.name)
                (d / d.name).write_text("only here")
                (d / "link").symlink_to(d.name)
            before = upgrade.inventory(old)
            after = upgrade.inventory(new)
            patch = base / "rollback.zip"
            upgrade.backup(old, before, after, patch)
            with upgrade.ZipFile(patch) as archive:
                self.assertNotIn("unchanged", archive.namelist())
            (new / "changed").write_text("other update")
            with self.assertRaises(RuntimeError):
                upgrade.restore(new, patch, base / "invalid")
            (new / "changed").write_text("new")
            upgrade.restore(new, patch, base / "restored")
            self.assertEqual(before, upgrade.inventory(base / "restored"))
            self.assertEqual(after, upgrade.inventory(new))

    @unittest.skipUnless(sys.platform == "darwin", "Darwin atomic swap")
    def test_atomic_exchange_does_not_leave_an_empty_path(self):
        with tempfile.TemporaryDirectory() as tmp:
            a, b = Path(tmp) / "a", Path(tmp) / "b"
            a.mkdir()
            b.mkdir()
            (a / "first").touch()
            (b / "second").touch()
            upgrade.exchange(a, b)
            self.assertTrue((a / "second").exists())
            self.assertTrue((b / "first").exists())


if __name__ == "__main__":
    unittest.main()
