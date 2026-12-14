# Selected original Ninebot recovery port — internal Build65

Pinned origin pair: `ffc00a1409a19f1339804aefcafa33602ce229ad` → `75d6b348406041adefd43aeea2d4b73543571dc9`. Before import the four selected paths were byte-identical to the baseline archive. The files are copied byte-for-byte from the already supplied candidate archive, not rewritten or synthesized. No upstream version lock, authentication, profile IDs, other output protocols, DerPlay UI or R518 settings changed.

| Path | Reviewed source delta |
|---|---|
| App/NinebotOutput.swift | Decoder factory injection for the upstream recovery fixture; queued retry, one pending IDR, invalidation on parameter change, dependent-frame continuity guard, cancellation and autorelease pools. |
| App/NinebotH264Encoder.swift | Upstream configurable keyframe interval, with original default of 1 second; existing DerPlay caller behavior remains unchanged. |
| App/InstrumentVideoCanvas.swift | Split cache disposal from overlay reset, retaining original full reset behavior; no new memory-pressure call site claimed. |
| Tools/Ninebot43Smoke.swift | Original Apple integration fixture for an interrupted decode followed by one recovery IDR. |

Source-disposition evidence: exact archive hashes and the new `Tools/test_ninebot_upstream_port.py` test; Apple VideoToolbox/CoreVideo, local instrument socket and real-device acceptance remain pending. `bash Tools/test_ninebot43.sh` must pass in a suitable Apple environment before runtime acceptance. No real provider version replacement, actual hardware improvement, or complete upstream synchronization is claimed. Remaining changed paths retain their individual review dispositions.
