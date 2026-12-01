#!/usr/bin/env python3
"""Verify the embedded ZEEHO 6.2 compatibility implementation using hashes only.

The historical upstream source snapshots are intentionally not shipped.  The
manifest keeps their SHA-256/Git blob references, while embedded block hashes
and hashes of the shared unchanged helpers protect the current implementation.
"""
from __future__ import annotations

import hashlib
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = json.loads((ROOT / "DerPlay/legacy62-hash-manifest.json").read_text(encoding="utf-8"))


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def without_localization(text: str) -> str:
    """Remove only the known CWL presentation wrapper before comparing upstream helpers."""
    def expand(match: re.Match[str]) -> str:
        key, expressions = match.group(1), match.group(2)
        for index, expression in enumerate(re.findall(r"String\(describing: ([^)]+)\)", expressions), 1):
            key = key.replace("{" + str(index) + "}", "\\(" + expression + ")")
        return '"' + key + '"'

    text = re.sub(r'CWL\("([^"\n]*)", \[(.*?)\]\)', expand, text)
    return re.sub(r'CWL\(("[^"\n]*")\)', r"\1", text)


legacy = (ROOT / "App/Zeeho62Legacy.swift").read_text(encoding="utf-8")
for name, expected in MANIFEST["embedded_blocks"].items():
    start = f"    // BEGIN ORIGINAL62 {name}\n"
    end = f"    // END ORIGINAL62 {name}"
    assert legacy.count(start) == 1 and legacy.count(end) == 1, f"missing/duplicate block: {name}"
    block = legacy.split(start, 1)[1].split(end, 1)[0]
    block = "".join(line[4:] + "\n" for line in block.splitlines())
    assert sha256(block.encode("utf-8")) == expected, f"embedded 6.2 block changed: {name}"

# The original files are not copied into this project; their hashes remain in
# the manifest. Verify the shared current files against those original hashes.
for name in MANIFEST["shared_original_files"]:
    current = without_localization((ROOT / "App" / name).read_text(encoding="utf-8"))
    expected = MANIFEST["original_files"][name]["sha256"]
    assert sha256(current.encode("utf-8")) == expected, f"shared 6.2 helper changed: {name}"

protocol = (ROOT / "App/TailingProtocol.swift").read_text(encoding="utf-8")
start = protocol.index("extension Data")
end = protocol.index("enum TailingError")
helpers = protocol[start:end].strip()
assert sha256(helpers.encode("utf-8")) == MANIFEST["shared_helpers_sha256"], "shared protocol helpers changed"

native = (ROOT / "App/NativeReceiver.swift").read_text(encoding="utf-8")
assert "private let zeeho62 = Zeeho62Legacy.ZeehoOutput()" in native
assert "self.zeeho62.start(" in native and "self.zeeho62.append(" in native and "zeeho62.stop()" in native

settings = (ROOT / "App/ReceiverViewController.swift").read_text(encoding="utf-8")
cases = re.search(r"private enum HeadUnitOutput: Int \{.*?\bcase ([^\n]+)", settings, re.S)
assert cases, "HeadUnitOutput persisted identifiers not found"
assert [name.strip() for name in cases.group(1).split(",")] == [
    "browser", "carLife", "airPlay", "tailing", "ninebot", "zeeho",
    "ninebotSeven", "ninebot43", "zeehoSEPlus", "zeehoAE2", "cfmoto5", "cfmoto62"
], "persisted output IDs changed"

print("PASS: ZEEHO 6.2 embedded blocks match manifest hashes")
print("PASS: shared socket, identity and protocol helpers match original hashes")
print("PASS: native receiver wiring and persisted output IDs are unchanged")
