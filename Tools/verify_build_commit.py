#!/usr/bin/env python3
"""Require the built app to report exactly the selected CI source revision."""
import pathlib, plistlib, re, sys
if len(sys.argv) != 3:
    raise SystemExit("usage: verify_build_commit.py APP_INFO_PLIST EXPECTED_SHA")
expected = sys.argv[2]
info = plistlib.loads(pathlib.Path(sys.argv[1]).read_bytes())
if not re.fullmatch(r"[0-9a-f]{40}", expected) or info.get("DerPlaySourceCommit") != expected:
    raise SystemExit("built app Git commit mismatch")
print("PASS: built app Git commit " + expected)
