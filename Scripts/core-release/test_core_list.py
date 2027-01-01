import os
import unittest

from core_list import add, seal, unseal
from core_names import downloadable

SHA = "a" * 64


class CoreListTests(unittest.TestCase):
    def test_keeps_older_builds_in_order(self):
        cores = add(add([], "xemu", 1, SHA, 5), "ares", 2, SHA, 5, "0.5")
        cores = add(cores, "xemu", 3, SHA, 5)
        self.assertEqual([(c["name"], c["build"]) for c in cores], [("ares", 2), ("xemu", 1), ("xemu", 3)])
        self.assertEqual(cores[0]["needsApp"], "0.5")
        self.assertNotIn("needsApp", cores[1])

    def test_a_build_is_never_changed_or_older(self):
        cores = add([], "ares", 2, SHA, 5)
        self.assertEqual(add(cores, "ares", 2, SHA, 5), cores)
        for build, sha in ((2, "b" * 64), (1, SHA)):
            with self.assertRaises(ValueError):
                add(cores, "ares", build, sha, 5)

    def test_refuses_what_is_no_build(self):
        for build, sha, size, app in ((0, SHA, 5, None), (1, "A" * 64, 5, None), (1, SHA, 0, None), (1, SHA, 5, "new")):
            with self.assertRaises(ValueError):
                add([], "ares", build, sha, size, app)

    def test_notes_what_a_build_needs(self):
        core = add([], "ares", 1, SHA, 5, needs_macos="15.0", has_libraries=True)[0]
        self.assertEqual((core["needsMacOS"], core["hasLibraries"]), ("15.0", True))

    def test_only_cores_that_omniemu_fetches(self):
        path = os.path.join(os.path.dirname(__file__), "../../Sources/OmniEmu/Emulators/LibretroCoreID.swift")
        with open(path) as file:
            cores = downloadable(file.read())
        self.assertLessEqual({"nestopia", "mame", "dosbox_pure", "pcee2", "xemu_chihiro"}, set(cores))
        self.assertTrue({"fbneo", "shadps4"}.isdisjoint(cores))

    def test_the_signed_file_holds_the_list_unchanged(self):
        self.assertEqual(unseal(seal(b'{"cores": []}', "c2ln")), (b'{"cores": []}', "c2ln"))


if __name__ == "__main__":
    unittest.main()
