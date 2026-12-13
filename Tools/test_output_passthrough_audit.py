#!/usr/bin/env python3
"""Guard the already-native output paths against accidental video re-encoding."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
checks = {
    "App/H264Surface.swift": ["AVSampleBufferDisplayLayer", "AnnexB.lengthPrefixed"],
    "App/VideoOutputServer.swift": ["AnnexB.lengthPrefixed", "FragmentedMP4.fragment"],
    "App/FragmentedMP4.swift": ["func fragment(", "accessUnit"],
    "App/CarLifeOutput.swift": ["AnnexB.units", "session.video("],
    "App/CarLinkDirect.swift": ["AnnexB.lengthPrefixed", "cw_clink_video("],
    "App/CarLinkRelay.swift": ["AnnexB.lengthPrefixed"],
}
for relative, required in checks.items():
    source = (ROOT / relative).read_text()
    for token in required:
        assert token in source, f"{relative}: missing native packet path {token}"
    for forbidden in ("VTCompressionSessionCreate", "VTDecompressionSessionCreate", "TailingH264Decoder"):
        assert forbidden not in source, f"{relative}: unexpected decode/encode path {forbidden}"
print(f"PASS: {len(checks)} existing local/browser/AirPlay/CarLife/CarLink source paths remain compressed-video passthrough")
