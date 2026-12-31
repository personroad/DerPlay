#!/usr/bin/env python3
"""Offline paired device evidence register. No device access, no automatic physical-test claims."""
import argparse
import hashlib
import json
import math
from pathlib import Path
from statistics import median

BUILDS = {"261": "bdf66699236601539dcace6850d27eb42b6b9e7b",
          "268": "85408fd9b5796fa507209e5d4868dcd9bda32ec2"}
MODES = ("local", "browser", "carlife", "easyconn-generic")
METRICS = {
    "first_frame_ms": "ms", "video_e2e_ms": "ms", "audio_e2e_ms": "ms",
    "av_offset_ms": "ms (audio minus video)", "cpu_mean_pct": "% of one core",
    "cpu_peak_pct": "% of one core", "footprint_mean_mib": "MiB",
    "footprint_peak_mib": "MiB", "display_fps": "frames/s", "video_drops": "count",
    "video_stalls": "count", "audio_interruptions": "count", "energy_wh": "Wh",
    "power_mean_w": "W", "thermal_max": "0 nominal / 1 fair / 2 serious / 3 critical",
    "stable_duration_s": "s without failure"}
CONFIG = ("device_model", "os_version", "peer_model_software", "codec", "resolution", "fps_limit",
          "audio_route_format", "network", "workload_id", "preview_state", "brightness",
          "ambient_and_start_thermal", "battery_range_and_power_setup", "build_configuration",
          "instrumentation", "warmup_s", "duration_s")
COUNTS = {"video_drops", "video_stalls", "audio_interruptions", "thermal_max"}


def template():
    return {"schema": 1, "scope": "physical-device", "pairs": [
        {"mode": mode, "trial": trial, "config": dict.fromkeys(CONFIG), "runs": {
            build: {"commit": commit, "config": dict.fromkeys(CONFIG), "metrics": {
                name: {"value": None, "method": None, "evidence": None, "sha256": None}
                for name in METRICS}} for build, commit in BUILDS.items()}}
        for mode in MODES for trial in range(1, 4)]}


def valid_config(config):
    if not isinstance(config, dict) or set(config) != set(CONFIG):
        raise ValueError("invalid config fields")
    for key in CONFIG:
        val = config[key]
        if key in ("warmup_s", "duration_s"):
            if type(val) not in (int, float) or not math.isfinite(val) or val < 0 or (key == "duration_s" and val == 0):
                raise ValueError(f"invalid {key}")
        elif not isinstance(val, str) or not val.strip():
            raise ValueError(f"missing {key}")


def measured(item, name, root):
    if set(item) != {"value", "method", "evidence", "sha256"}:
        raise ValueError(f"invalid metric fields: {name}")
    value = item["value"]
    if value is None:
        if any(item[k] is not None for k in ("method", "evidence", "sha256")):
            raise ValueError(f"partial metric without value: {name}")
        return None
    if type(value) not in (int, float) or not math.isfinite(value) or (name != "av_offset_ms" and value < 0):
        raise ValueError(f"invalid value: {name}")
    if name in COUNTS and value != int(value):
        raise ValueError(f"noninteger count: {name}")
    if name == "thermal_max" and value > 3:
        raise ValueError("thermal state outside 0..3")
    method, rel, digest = (item[k] for k in ("method", "evidence", "sha256"))
    if not all(isinstance(v, str) and v.strip() for v in (method, rel, digest)):
        raise ValueError(f"missing method/evidence/hash: {name}")
    path = (root / rel).resolve()
    if Path(rel).is_absolute() or not path.is_relative_to(root) or not path.is_file() or path.stat().st_size == 0:
        raise ValueError(f"evidence missing or outside root: {rel}")
    with path.open("rb") as f:
        h = hashlib.sha256()
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
        actual = h.hexdigest()
    if actual != digest.lower():
        raise ValueError(f"evidence SHA256 mismatch: {rel}")
    return value


def summarize(data, root):
    if data.get("schema") != 1 or data.get("scope") != "physical-device":
        raise ValueError("requires physical-device evidence manifest (not proof of its provenance)")
    root = root.resolve()
    collected = {(m, k): [] for m in MODES for k in METRICS}
    seen = set()
    mode_configs = {}
    metric_methods = {}
    for pair in data["pairs"]:
        mode, trial, config, runs = (pair[k] for k in ("mode", "trial", "config", "runs"))
        if mode not in MODES or type(trial) is not int or trial < 1 or (mode, trial) in seen:
            raise ValueError("invalid or duplicate trial")
        seen.add((mode, trial))
        if set(runs) != set(BUILDS):
            raise ValueError("requires Build261 and Build268")
        results = {}
        for build, commit in BUILDS.items():
            run = runs[build]
            if run["commit"] != commit or set(run["metrics"]) != set(METRICS):
                raise ValueError("wrong commit or metric set")
            results[build] = {k: measured(v, k, root) for k, v in run["metrics"].items()}
            if any(v is not None for v in results[build].values()):
                valid_config(config)
                valid_config(run["config"])
                if run["config"] != config:
                    raise ValueError("run config differs from paired reference")
                if mode_configs.setdefault(mode, config) != config:
                    raise ValueError("different config across trials in same mode")
                for avg, peak in (("cpu_mean_pct", "cpu_peak_pct"), ("footprint_mean_mib", "footprint_peak_mib")):
                    a, b = results[build][avg], results[build][peak]
                    if a is not None and b is not None and a > b:
                        raise ValueError(f"mean exceeds peak: {avg}")
        for name in METRICS:
            a, b = results["261"][name], results["268"][name]
            if a is None or b is None:
                continue
            if runs["261"]["metrics"][name]["method"] != runs["268"]["metrics"][name]["method"]:
                raise ValueError(f"different measurement methods: {name}")
            method = runs["261"]["metrics"][name]["method"]
            if metric_methods.setdefault((mode, name), method) != method:
                raise ValueError(f"different method across trials: {name}")
            collected[mode, name].append((a, b))
    rows = []
    for (mode, name), pairs in collected.items():
        n = len(pairs)
        rows.append({"mode": mode, "metric": name, "unit": METRICS[name], "paired_trials": n,
                     "build261_median": median(a for a, b in pairs) if n else None,
                     "build268_median": median(b for a, b in pairs) if n else None,
                     "paired_delta_median": median(b-a for a,b in pairs) if n else None,
                     "status": "review-required" if n >= 3 else "insufficient-pairs" if n else "pending"})
    return {"scope": "submitted physical-device evidence; provenance and measurement quality require human review",
            "device_acceptance": "not-determined", "metrics_with_pairs": sum(r["paired_trials"] > 0 for r in rows),
            "metrics_with_three_pairs": sum(r["paired_trials"] >= 3 for r in rows), "rows": rows}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    t = sub.add_parser("template"); t.add_argument("output", type=Path)
    s = sub.add_parser("summarize"); s.add_argument("manifest", type=Path); s.add_argument("--evidence-root", type=Path, required=True); s.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    try:
        result = template() if args.command == "template" else summarize(json.loads(args.manifest.read_text(encoding="utf-8")), args.evidence_root)
        with args.output.open("x", encoding="utf-8") as f:
            json.dump(result, f, indent=2, ensure_ascii=False, allow_nan=False); f.write("\n")
    except (ValueError, KeyError, TypeError, OSError) as exc:
        parser.exit(2, f"Rejected: {exc}\n")

if __name__ == "__main__":
    main()
