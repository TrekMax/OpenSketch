#!/usr/bin/env python3
"""Run all Swift tests and merge coverage from every test bundle on macOS."""
import json
import pathlib
import subprocess

root = pathlib.Path(__file__).resolve().parent.parent
subprocess.run(["swift", "test", "--enable-code-coverage"], cwd=root, check=True)
bin_path = pathlib.Path(subprocess.check_output(
    ["swift", "build", "--show-bin-path"], cwd=root, text=True).strip())
profile = bin_path / "codecov/default.profdata"
binaries = sorted(bundle / "Contents/MacOS" / bundle.stem
                  for bundle in bin_path.glob("*.xctest"))
if not binaries or not all(binary.is_file() for binary in binaries):
    raise SystemExit("Test bundle executables were not found")
command = ["xcrun", "llvm-cov", "export", str(binaries[0])]
for binary in binaries[1:]:
    command += ["-object", str(binary)]
command += ["-instr-profile", str(profile), "-summary-only"]
report = json.loads(subprocess.check_output(command, cwd=root))
output = root / "build/coverage"
output.mkdir(parents=True, exist_ok=True)
(output / "merged.json").write_text(json.dumps(report), encoding="utf-8")
files = {}
for unit in report["data"]:
    for entry in unit["files"]:
        path = pathlib.Path(entry["filename"]).resolve()
        try:
            relative = path.relative_to(root / "Sources")
        except ValueError:
            continue
        files[str(relative)] = entry["summary"]["lines"]
modules = {}
for path, lines in sorted(files.items()):
    aggregate = modules.setdefault(path.split("/")[0], {"covered": 0, "count": 0})
    for key in ("covered", "count"):
        aggregate[key] += lines[key]
for name, lines in modules.items():
    lines["percent"] = 100 * lines["covered"] / lines["count"] if lines["count"] else 0
    print(f"{name}: {lines['covered']}/{lines['count']} lines ({lines['percent']:.2f}%)")
summary = {"modules": modules, "files": dict(sorted(files.items()))}
(output / "summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
print(f"Merged report: {output / 'summary.json'}")
