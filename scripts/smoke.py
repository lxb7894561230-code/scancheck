"""Independent CLI verification: run the compiled executable against synthetic files."""
import json
from pathlib import Path
import subprocess, sys

root = Path(__file__).resolve().parents[1]
exe = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else root / "_build/native/debug/build/cmd/main/main.exe"

cases = [
    ("synthetic.pcd", "contract.json", 0, "pass"),
    ("synthetic_binary.pcd", "contract.json", 0, "pass"),
    ("synthetic.pcd", "wrong_unit.json", 2, "fail"),
    ("synthetic.pcd", "no_anchors.json", 3, "unverified"),
    ("truncated.pcd", "contract.json", 1, "error"),
]
for pcd, contract, code, status in cases:
    p = subprocess.run([str(exe), str(root/"examples"/pcd), str(root/"examples"/contract)],
                       capture_output=True, text=True, check=False)
    assert p.returncode == code, (pcd, contract, p.returncode, p.stdout, p.stderr)
    report = json.loads(p.stdout)
    assert report["status"] == status, report
    if status == "pass":
        assert report["finite_points"] == 4
        assert max(abs(c - e) for c,e in zip(report["observed_min_mm"], [-100,200,300])) < 1e-6
        assert max(abs(c - e) for c,e in zip(report["observed_max_mm"], [100,300,400])) < 1e-6
        assert not report["viewpoint_used"]
    print(f"PASS {pcd} / {contract}: exit {code}, {status}")
print(f"{len(cases)}/{len(cases)} CLI acceptance cases passed.")
