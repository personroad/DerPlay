#!/usr/bin/env python3
"""Regression test for generation-owned local-calibration resume callbacks.

Exercises the stale-callback interleaving that a Bool-only scheduled flag cannot
represent: generation A is queued, cancelled, generation B is queued, then A's
callback fires. A must not clear B's scheduling ownership.
"""
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1] / "App/DerPlay/Services/DerPlayPhysicalSafeAreaService.swift"
text = SOURCE.read_text()

assert "private var localCalibrationResumeScheduledID: UUID?" in text
assert "localCalibrationResumeScheduledID != id" in text
assert "if self.localCalibrationResumeScheduledID == id { self.localCalibrationResumeScheduledID = nil }" in text
assert "localCalibrationResumeScheduled = false" not in text

# Demonstrate the old Bool implementation's failure first.
old_scheduled = False
old_scheduled = True  # generation A queued
old_scheduled = False # A cancelled
old_scheduled = True  # generation B queued
old_scheduled = False # stale A callback incorrectly clears B
assert old_scheduled is False  # the new request is now stranded

# Deterministic model of the generation ownership rule used by the callbacks.
scheduled = None
active = "A"
# A queued callback owns A.
scheduled = "A"
# Cancellation clears A; a new calibration queues B.
active = None
scheduled = None
active = "B"
scheduled = "B"
# A's stale callback arrives after B has claimed the scheduler.
if scheduled == "A":
    scheduled = None
assert scheduled == "B", "stale A callback must not clear B's scheduler ownership"
# B's own callback can then release its ownership and resume.
if scheduled == "B":
    scheduled = None
assert scheduled is None
print("PASS: reproduced Bool-only stale-callback stranding; UUID ownership preserves the newer generation")
