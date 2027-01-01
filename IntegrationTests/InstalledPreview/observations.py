"""Pure checks on the fixed classification fields emitted by Client.swift."""
from typing import NamedTuple


def selected(source, mode):
    if source == "abc" and mode == "none":
        return source
    if mode in ("ko", "en") and source in (mode, "preview"):
        return mode
    return "unverified"


def phases(action):
    if action in ("f19-first", "f19-switch-first", "f19-pair-first"):
        # The tagged g follows the F19 event(s) in the same driver process.
        return [action, "finish", "commit"]
    prefix = [action] if action in ("toggle", "system-previous", "f19") else []
    return prefix + ["first", "finish", "commit"]


class Observation(NamedTuple):
    initial: str
    before: str
    first: str
    text: str
    marked: str
    leftover: str
    final: str
    live: str
    ready: str
    context: str
    lead: str
    focus_mode: str
    before_mode: str
    ingress: str
    ingress_mode: str
    first_mode: str
    first_context: str
    final_mode: str
    focus_to_key_us: str

    def agrees(self, expected, action):
        # The preview registers distinct input mode IDs and source IDs with
        # the same spelling. Native ABC is a layout without an IMK mode.
        language = "en" if expected == "abc" else expected
        if not (selected(self.first, self.first_mode) == self.first_context == expected
                and selected(self.final, self.final_mode) == self.context == expected
                and self.lead == self.text == language
                and self.marked == ("true" if expected == "ko" else "false")
                and self.leftover == "false" and self.live == self.ready == "true"):
            return False
        # At a settled visit the source should already agree on focus. For
        # fast visits/switches allow it to settle until the tagged keyDown.
        if action == "toggle":
            # Typing Korean after a missed shortcut on an already Korean
            # window must not count as a successful EN to KO transition.
            initial = selected(self.initial, self.focus_mode)
            if (initial, expected) not in (("en", "ko"), ("ko", "en")):
                return False
        if action == "visit" and selected(self.initial, self.focus_mode) != expected:
            return False
        if selected(self.ingress, self.ingress_mode) != expected or not self.focus_to_key_us.isdecimal():
            return False
        if action == "visit-fast" or action.endswith("-first"):
            return True
        return selected(self.before, self.before_mode) == expected
