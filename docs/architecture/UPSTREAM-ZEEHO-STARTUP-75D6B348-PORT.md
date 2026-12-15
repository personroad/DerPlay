# Pinned Zeeho discovery and startup diagnosis port

Candidate `75d6b348406041adefd43aeea2d4b73543571dc9`; baseline `ffc00a1409a19f1339804aefcafa33602ce229ad`. No pin promotion or remote fetch.

Exact imports: TailingConnection, TailingProtocol, ZeehoDiscovery, ZeehoCapabilities and TailingDiscoverySmoke. The five paths were independently reversed to baseline bytes (or absent paths) and reapplied to candidate bytes. This is source-level rollback, not full engine rollback.

Adapted discovery preserves saved valid address priority, treats Bonjour as a hint, and retains TCP verification and fallback scan. Manual Zeeho discovery is integrated with the existing settings and checks mode/network/presenter before applying a result; legacy 6.2 protocol source unchanged. Capability bitmap logging does not alter negotiated settings. Default XOR and length checks remain strict; no live opt-out caller.

Startup milestones flow from actual control/RECORD/SETUP/video connection callbacks via SDK into the existing Core progress state. Verification and picture arrival remain distinct from milestones; original recovery budget, generation checks, iAP2 probe and host timers retained. No fabricated PTS.

Validation: 48 Core and 7 SDK tests; Linux actual Tailing frame parser and neutral discovery matching record, startup wiring, actual media/BMS fixture, profile/legacy/Bonjour/mirror guards, source ownership and Swift syntax. The Linux fixture does not exercise Darwin Bonjour or actual TCP/vehicle discovery. Apple first-video smoke attempted and failed at missing xcrun; no Apple build, real device or performance acceptance. The three adapted test shell scripts are source updates, not proof of their Apple execution. NativeReceiver, ReceiverViewController, localization, project and other unrelated upstream hunks remain under review. Full provider replacement, actual runtime rollback and release gates remain open.
