#!/usr/bin/env python3
"""Fail closed on missing binaries, architecture/platform mismatch or stalled Apple tools."""
import pathlib
import re
import shlex
import subprocess
import sys

BINARIES = (
    "TDSCarKit",
    "PlugIns/ProjectionWidget.appex/ProjectionWidget",
    "Frameworks/CarWithinNativeUnit.framework/CarWithinNativeUnit",
    "Frameworks/DerPlayNativeBoundary.framework/DerPlayNativeBoundary",
    "Frameworks/DerPlayIntegrationContracts.framework/DerPlayIntegrationContracts",
)


def apple_tool(*args, timeout=30):
    command = ["xcrun", *map(str, args)]
    print("[IPA] " + shlex.join(command), flush=True)
    try:
        result = subprocess.run(command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE, text=True, timeout=timeout, check=True)
    except subprocess.TimeoutExpired as exc:
        raise SystemExit(f"[IPA] Tool timeout ({timeout}s): {shlex.join(command)}") from exc
    except subprocess.CalledProcessError as exc:
        if exc.stdout:
            print(exc.stdout, flush=True)
        if exc.stderr:
            print(exc.stderr, file=sys.stderr, flush=True)
        raise SystemExit(f"[IPA] Tool failed ({exc.returncode}): {shlex.join(command)}") from exc
    if result.stderr:
        print(result.stderr, file=sys.stderr, flush=True)
    print(result.stdout, end="" if result.stdout.endswith("\n") else "\n", flush=True)
    return result.stdout


def verify(app):
    for relative in BINARIES:
        binary = pathlib.Path(app) / relative
        if not binary.is_file():
            raise SystemExit(f"[IPA] Missing binary: {binary}")
        architectures = apple_tool("lipo", "-archs", binary).split()
        if "arm64" not in architectures:
            raise SystemExit(f"[IPA] Missing arm64: {binary}: {architectures}")
        platforms = apple_tool("vtool", "-show-build", binary)
        if not re.search(r"platform[ \t]+IOS[ \t]*$", platforms, re.M):
            raise SystemExit(f"[IPA] Missing iOS platform: {binary}")
        print(f"[IPA] PASS: {relative}", flush=True)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: verify_candidate_ipa_binaries.py app-path")
    verify(sys.argv[1])
