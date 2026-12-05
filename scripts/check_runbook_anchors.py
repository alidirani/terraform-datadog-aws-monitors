"""Every runbook anchor a monitor links to must exist in RUNBOOK.md, and every section must be used.

Run: python3 scripts/check_runbook_anchors.py
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main() -> int:
    sections = set(re.findall(r"^## ([a-z-]+)$", (ROOT / "RUNBOOK.md").read_text(), re.M))

    aws = (ROOT / "modules/aws-monitors/main.tf").read_text()
    block = re.search(r"anchor = \{(.*?)\n  \}", aws, re.S)
    if not block:
        print("no anchor map in modules/aws-monitors/main.tf")
        return 1
    linked = set(re.findall(r'= "([a-z-]+)"', block.group(1)))

    security = (ROOT / "modules/security/main.tf").read_text()
    names = re.search(r"for a in \[([^\]]*)\]", security)
    linked |= set(re.findall(r'"([a-z-]+)"', names.group(1))) if names else set()

    missing, unused = sorted(linked - sections), sorted(sections - linked)
    for a in missing:
        print(f"RUNBOOK.md has no section '## {a}', but a monitor links to it")
    for a in unused:
        print(f"RUNBOOK.md section '## {a}' is linked by no monitor")
    print(f"{len(linked)} anchors checked")
    return 1 if missing or unused else 0


if __name__ == "__main__":
    sys.exit(main())
