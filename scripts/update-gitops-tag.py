#!/usr/bin/env python3
"""Update the image tag in the GitOps values file.

Usage:
    python3 scripts/update-gitops-tag.py <tag> [--file PATH]

The script rewrites the first `tag:` line it finds. Keep
`deploy/helm/values-gitops.yaml` limited to the application image tag so the
rewrite stays unambiguous.
"""

import argparse
import re
import sys
from pathlib import Path

TAG_PATTERN = re.compile(r"(?m)^(?P<indent>[ \t]*)tag:[ \t]*(?P<value>\S*)[ \t]*$")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tag", help="image tag to write")
    parser.add_argument(
        "--file",
        default="deploy/helm/values-gitops.yaml",
        help="values file to update (default: %(default)s)",
    )
    args = parser.parse_args()

    if not args.tag or args.tag.strip() != args.tag:
        parser.error("tag must be a non-empty value without surrounding spaces")

    path = Path(args.file)
    text = path.read_text(encoding="utf-8")

    match = TAG_PATTERN.search(text)
    if match is None:
        print(f"error: no 'tag:' line found in {path}", file=sys.stderr)
        return 1

    if match.group("value") == args.tag:
        print(f"image tag already set to {args.tag}")
        return 0

    updated = TAG_PATTERN.sub(
        lambda m: f"{m.group('indent')}tag: {args.tag}",
        text,
        count=1,
    )
    path.write_text(updated, encoding="utf-8")

    print(f"updated {path}: {match.group('value') or '<empty>'} -> {args.tag}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
