import unittest

from bfmeport.errors import BuildError
from bfmeport.patches import PATCHES, patched


class Patches(unittest.TestCase):
    def test_each_change_is_applied_once(self):
        for name, changes in PATCHES.items():
            out = patched(name, "start\n" + "".join(old for old, _ in changes) + "end\n")
            for _, new in changes:
                self.assertIn(new, out)

    def test_a_changed_engine_is_reported(self):
        for name in PATCHES:
            with self.assertRaises(BuildError):
                patched(name, "something else\n")


if __name__ == "__main__":
    unittest.main()
