"""Make a test-only copy of the existing live check in the disposable VM."""
import os
from pathlib import Path
import sys

if os.getenv("RUNNER_ENVIRONMENT") != "github-hosted":
    raise SystemExit("requires an isolated hosted Mac")
source = Path(sys.argv[1]).read_text()
original = "      event.postToPid(app.processIdentifier)"
if source.count(original) != 1:
    raise SystemExit("review changes to the live check before using this adapter")
Path(sys.argv[2]).write_text(source.replace(original, """
      let env = ProcessInfo.processInfo.environment
      guard env["RUNNER_ENVIRONMENT"] == "github-hosted",
        env["GITHUB_REPOSITORY"] == "limdoglim/gureum", env["GITHUB_ACTIONS"] == "true",
        app.bundleIdentifier == editorID, app.bundleURL?.standardizedFileURL.path == editorURL.path,
        !IsSecureEventInputEnabled()
      else { throw Stop("not_disposable_textedit") }
      try guardFocus()
      event.post(tap: .cghidEventTap)"""))
