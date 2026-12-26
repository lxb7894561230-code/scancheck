# ScanCheck / 点云工程验收工具 (prototype v0.1.0)

ScanCheck is a read-only engineering preflight for PCD 0.7 point clouds. It checks a **declared coordinate contract** before a scan is used in a metric engineering workflow. It does not infer units or frames from geometry, estimate extrinsics, change point files, or certify hardware calibration.

## Install and run

Install the [official MoonBit toolchain](https://www.moonbitlang.com/download). Native CLI verified on Linux x86-64; WSL2 is a possible Windows route but not tested here.

```sh
moon update
moon check --target native --deny-warn
moon build --target native
moon test --target native
moon run cmd/main --target native -- examples/synthetic.pcd examples/contract.json
python3 scripts/smoke.py
```

The executable prints one JSON report. Exit codes: 0 = passed the supplied contract; 1 = input/contract/decoding error; 2 = checks failed; 3 = insufficient independent anchors (unverified); 64 = invalid CLI invocation. No output is written to the input files. Use the executable rather than parsing human-readable logs.

Try `examples/wrong_unit.json`, `examples/no_anchors.json`, and `examples/truncated.pcd` to see the distinct negative outcomes.

## Contract

All expected coordinates, bounds, and translation values are expressed in millimetres. The stored point unit is explicitly supplied as `m`, `cm`, or `mm`. The source frame and target frame are nonempty identifiers. The quaternion is normalized and ordered **w,x,y,z**, representing an active source-to-target rotation; it is not Euler angles. The audited position is:

```text
p_target_mm = R(q) * (scale(source_unit) * p_source) + translation_mm
```

The PCD VIEWPOINT is never treated as a transform. It may simply describe the acquisition viewpoint. The independent reference anchors correspond to zero-based source record indices and surveyed target-frame coordinates; do not derive reference values from the same transform being tested. At least three well-separated, non-collinear references are needed for a pass. The triangle checks require a baseline and altitude greater than twice the acceptance tolerance, in both reference and observed positions. This is a conservative sufficiency check, not a proof that a calibration generalizes beyond the sampled points.

| Field | Meaning |
|---|---|
| source_frame, target_frame | Source/target names. Same-frame transforms must be identity. |
| source_unit | m, cm or mm; unknown is rejected. |
| rotation_wxyz, translation_mm | Explicit rigid transform. |
| bounds_min_mm, bounds_max_mm | Inclusive expected target-space AABB; min must be strictly less than max. |
| min_finite_ratio | Required fraction of complete finite, in-range XYZ rows, from (0, 1]. |
| max_outside_ratio | Maximum outside-envelope fraction of valid rows, from [0, 1]. |
| anchor_tolerance_mm | Positive distance tolerance, used for each independent reference. |
| anchors | Distinct point indices and independently measured expected target coordinates. At most 256. |

The report includes actual point count, number of invalid or excessive-coordinate rows, observed target envelope, invalid/outside ratios, per-anchor residuals and issue codes. An empty reference list is allowed but never yields `pass`. Parse errors, invalid thresholds, missing XYZ fields, incomplete payloads and unknown units fail closed.

## Implementation and boundaries

- [MoonPCD 0.1.0](https://mooncakes.io/docs/czm657/moonpcd) (MIT) does the PCD decoding (ASCII, binary, LZF binary-compressed); ScanCheck independently implements the metric contract, coordinate transform, complete-coordinate quality gates, and anchored verification. It is not another PCD decoder.
- [moonbitlang/x](https://mooncakes.io/docs/moonbitlang/x) provides native file reading for the CLI. All validation logic is MoonBit; Python is only used for external CLI smoke testing.
- The decoder limits packed records to 64 MiB and input to 128 MiB. The CLI rejects files beyond 128 MiB and contracts beyond 1 MiB. Not a streaming or large-scan tool yet.
- This does not assess surface completeness, physical measurement uncertainty, registration accuracy beyond supplied anchors, robot path safety, or arbitrary PLY files. A pass means the provided file satisfies the provided contract only.
- All examples are self-generated, with no real production scan, company source code or model files.
- Prototype source is Apache-2.0; dependency licenses apply separately.

## Current verification

Unit tests cover the three PCD encodings, field reorder, meter vs millimeter, transform direction, missing and malformed anchors, outliers, NaN rows, malformed metadata and truncated payload. The independent CLI smoke test loads synthetic files and checks both exit codes and metric bounds. The file outputs are not modified.
