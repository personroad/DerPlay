#!/usr/bin/env python3
"""Exercise the actual generic EasyConn relay against FFmpeg-generated H.264.
The CoreMedia canvas query is replaced only in the Linux smoke fixture with the known
320x240 fixture dimensions; the production implementation remains CoreMedia-validated.
"""
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "App"
CORE = ROOT / "Sources/DerPlayProtocolCore"


def run(*args):
    return subprocess.check_output([str(x) for x in args], text=True)


source = (APP / "Protocols/EasyConn/EasyConnVideoOutput.swift").read_text()
start = source.index("private struct GenericEasyConnH264Relay {")
end = source.index("/// PXC output.", start)
relay = source[start:end].replace("private struct GenericEasyConnH264Relay", "struct GenericEasyConnH264Relay", 1)
relay = re.sub(
    r"    private static func matchesCanvas\(_ parameters: VideoParameterSets, width: Int, height: Int\) -> Bool \{.*?\n    \}",
    "    private static func matchesCanvas(_ parameters: VideoParameterSets, width: Int, height: Int) -> Bool {\n        width == 320 && height == 240 && parameters.isComplete\n    }",
    relay,
    count=1,
    flags=re.S,
)
assert "CMVideoFormatDescriptionCreateFromH264ParameterSets" not in relay
fifo_source = (APP / "TailingDisplayProfile.swift").read_text()
fifo_start = fifo_source.index("struct ZeehoRelayBuffer {")
fifo_end = fifo_source.index("struct InstrumentFrameSize", fifo_start)
fifo = fifo_source[fifo_start:fifo_end]

with tempfile.TemporaryDirectory() as temp:
    temp = Path(temp)
    input_path = temp / "input.h264"
    output_path = temp / "output.h264"
    relay_path = temp / "GenericRelay.swift"
    relay_path.write_text("import Foundation\n" + fifo + "\n" + relay)
    binary = temp / "relay-smoke"
    run(
        "swiftc", "-swift-version", "5",
        CORE / "Binary.swift", CORE / "VideoCodec.swift", CORE / "AnnexB.swift", CORE / "Localization.swift",
        relay_path, ROOT / "Tools/GenericEasyConnRelaySmoke.swift", "-o", binary,
    )

    def frame_hashes(path):
        output = run("ffmpeg", "-v", "error", "-i", path, "-fps_mode", "passthrough", "-f", "framemd5", "-")
        return [line.split(",")[-1].strip() for line in output.splitlines() if line and not line.startswith("#")]

    for rate in (30, 60):
        for profile in ("baseline", "main", "high"):
            count = 90 if rate == 30 else 180
            run("ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", f"testsrc2=size=320x240:rate={rate}",
                "-frames:v", str(count), "-c:v", "libx264", "-threads", "1", "-profile:v", profile,
                "-x264-params", "aud=1:keyint=5:scenecut=0:repeat-headers=1:bframes=0", "-f", "h264", input_path)
            print(run(binary, input_path, output_path, profile, rate), end="")
            original, relayed = frame_hashes(input_path), frame_hashes(output_path)
            assert len(original) == len(relayed) == count
            assert original == relayed, "decoded pixels changed during H.264 relay"
            print(f"PASS {profile} @ {rate} FPS: {count} relayed frames; pixel hashes identical; dedicated legacy Baseline path still rejects non-Baseline")
