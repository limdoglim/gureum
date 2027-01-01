"""Offline protocol tests only. No input sources, UI events or settings."""
import unittest

from observations import Observation, phases


class ObservationTests(unittest.TestCase):
    ko = Observation(*"ko ko ko ko true false ko true true ko ko ko ko ko ko ko ko ko 75000".split())
    en = Observation(*"en en en en false false en true true en en en en en en en en en 50000".split())
    abc = Observation(*"ko abc abc en false false abc true true abc en ko none abc none none abc none 40000".split())

    def test_synthetic_controls(self):
        self.assertTrue(self.ko.agrees("ko", "visit"))
        self.assertTrue(self.en.agrees("en", "visit"))
        self.assertTrue(self.abc.agrees("abc", "select-abc"))
        self.assertFalse(self.abc.agrees("en", "select-en"))

    def test_blue_source_with_latin_or_stale_context_is_rejected(self):
        for key in ("initial", "before", "first", "text", "final", "context", "lead", "focus_mode",
                    "before_mode", "ingress", "ingress_mode", "first_mode", "first_context", "final_mode"):
            with self.subTest(field=key):
                self.assertFalse(self.ko._replace(**{key: "en"}).agrees("ko", "visit"))
                self.assertFalse(self.en._replace(**{key: "ko"}).agrees("en", "visit"))

    def test_parent_requires_explicit_matching_mode(self):
        parent = self.ko._replace(ingress="preview", first="preview", final="preview")
        self.assertTrue(parent.agrees("ko", "visit"))
        self.assertFalse(parent._replace(first_mode="none").agrees("ko", "visit"))
        self.assertFalse(parent._replace(ingress="outside").agrees("ko", "visit"))
        self.assertFalse(parent._replace(ingress="abc").agrees("ko", "visit"))

    def test_missing_observations_and_invalid_composition_fail_closed(self):
        for key, value in (("first_mode", "none"), ("ingress", "missing"), ("focus_to_key_us", "missing"),
                           ("marked", "false"), ("leftover", "true"), ("live", "false"), ("ready", "false")):
            with self.subTest(field=key):
                self.assertFalse(self.ko._replace(**{key: value}).agrees("ko", "visit-fast"))

    def test_fast_return_must_settle_by_first_event(self):
        changed = self.ko._replace(initial="en", focus_mode="en", before="en", before_mode="en")
        self.assertFalse(changed.agrees("ko", "visit"))
        for action in ("visit-fast", "f19-switch-first"):
            self.assertTrue(changed.agrees("ko", action))
            self.assertFalse(changed._replace(ingress="en").agrees("ko", action))

    def test_burst_includes_exactly_one_synthetic_first_key(self):
        for action in ("f19-first", "f19-switch-first", "f19-pair-first"):
            self.assertEqual(phases(action), [action, "finish", "commit"])
        self.assertEqual(phases("toggle"), ["toggle", "first", "finish", "commit"])
        self.assertEqual(phases("visit-fast"), ["first", "finish", "commit"])


if __name__ == "__main__":
    unittest.main()
