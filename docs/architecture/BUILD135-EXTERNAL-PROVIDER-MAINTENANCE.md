# Build135 maintenance: independent provider export and external consumption

Scope: candidate-only build tooling, not provider or SDK source changes. The existing `prebuilt` gate builds both products from one checkout. It cannot demonstrate consumption of a different provider revision. The new explicit entry points retain all existing four modes and do not change the stable project.

```sh
# On macOS, from a clean producer checkout that includes the export tool:
bash Tools/build_native_link_candidate.sh provider-only /absolute/fresh/producer-evidence
# From a separate clean consumer checkout containing the producer's Git history:
bash Tools/build_native_link_candidate.sh external-prebuilt /absolute/fresh/consumer-evidence /absolute/fresh/producer-evidence
```

Both modes require Xcode/iPhoneOS SDK, fresh external (or ignored build) directories, and clean source. Producer exports only the two flat native frameworks. Consumer verifies the exact producer commit/tree, revision and provider/adapter lock, source membership and bytes, exact SDK/shared native input hashes and Apple toolchain text, all framework file hashes, then copies and rechecks the pair. A host-only commit difference cannot satisfy the different-provider-byte gate. Public interfaces must not import the private transport/crypto modules; app-only PBX membership remains free of provider implementation. The existing real Mach-O linkage, symbol ownership, platform and embedded binary equality checks are retained, followed by another manifest check. No automatic fallback to a locally rebuilt provider. This local integrity check is not a cryptographic attestation or ABI certification.

Local evidence: six Python integrity fixtures pass, including actual historical Build134 (`1bef236`) and current Build135 Git source identities, with identical SDK/shared input context and different provider source hashes. The fixture framework contents are explicitly not Mach-O. Build134 did not yet contain these export commands; the historical identity check is NOT a real Build134 binary export. Future compatible producer revisions containing the new tooling can use the entry points. CI candidate source-review runs the fixtures with full Git history. Three actual project graphs, candidate dispatch/fresh-directory checks, provider lock, snapshots, source ownership and 13 provenance unit tests pass. Both new modes return 127 without Xcode; no Apple binaries or product launch were tested. Actual different-revision Apple compile/link, functional upgrade and rollback, runtime, device, performance and signing remain open. No new package, numbered Build, upstream pin, stable reference or release.
