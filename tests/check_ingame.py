"""Check one complete MWSE session against the adjacent Crafting Framework runner."""

import argparse
from collections import Counter
from pathlib import Path
import re
import sys


def check(runner, log):
    if len(re.findall(r"^Morrowind Script Extender .* hooked\.", log, re.MULTILINE)) != 1:
        raise ValueError("Expected one full MWSE session, including the startup banner")
    labels = re.findall(r'^check\("([^"]+)",', runner, re.MULTILINE)
    if not labels or len(labels) != len(re.findall(r"^check\(", runner, re.MULTILINE)):
        raise ValueError("Cannot read the full step list from ingame.lua")
    expected = [f"{phase} {label}" for label in labels for phase in ("Running", "Passed")]
    expected.append(f"{len(labels)}/{len(labels)} complete. PASS")
    steps = []
    failures = []
    diagnostics = Counter()
    first_line = {}
    in_negative_test = False
    expected_error = "[Recipe: ERROR] For recipe cftest_explicit, required tool has not been registered"
    for number, line in enumerate(log.splitlines(), 1):
        if line.startswith("[CF test] "):
            entry = line[len("[CF test] "):]
            steps.append(entry)
            in_negative_test = entry.startswith("Running ") and entry.endswith("API behavior and missing integrations")
        if re.search(r"Morrowind has crashed!|Exception: EXCEPTION_|An unhandled exception occurred", line, re.I):
            failures.append(f"Native or unhandled exception on line {number}")
        if line.endswith(expected_error):
            if in_negative_test:
                in_negative_test = False
                continue
            failures.append(f"Unexpected negative-test error on line {number}")
        if re.search(r"\b(?:error|fatal|exception)\b", line, re.I):
            message = re.sub(r"^\[\d\d:\d\d:\d\d\.\d+\] ", "", line)
            diagnostics[message] += 1
            first_line.setdefault(message, number)
        if re.search(r"(?i)(?:crafting\s*framework.*\b(?:error|fatal)\b|"
                     r"\b(?:error|fatal)\b.*crafting\s*framework|"
                     r"^\s+.*[\\/]craftingframework[\\/].*\.lua:\d+:)", line):
            failures.append(f"Framework error or traceback on line {number}")

    for i, target in enumerate(expected):
        actual = steps[i] if i < len(steps) else "<end of log>"
        if actual != target:
            failures.append(f"Expected {target!r}, got {actual!r}")
            break
    if len(steps) > len(expected):
        failures.append("Extra steps or multiple sessions in the same log")
    for message, count in diagnostics.most_common():
        print(f"Review line {first_line[message]} ({count} occurrences) {message}")
    if failures:
        raise ValueError("\n".join(failures[:6]))
    print(f"Matched all {len(labels)} steps. Review diagnostics, loads and candidate identity before acceptance.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    args = parser.parse_args()
    try:
        check(Path(__file__).with_name("ingame.lua").read_text(encoding="utf-8"),
              args.log.read_text(encoding="utf-8", errors="replace"))
    except (OSError, ValueError) as exc:
        sys.exit(str(exc))
