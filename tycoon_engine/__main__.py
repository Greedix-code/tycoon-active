"""Read-only package validation command; never opens a campaign database."""
import argparse
import json
from pathlib import Path

from . import ENGINE_VERSION
from .modules import PackageError, load_package


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("package", type=Path)
    parser.add_argument("--expected-digest")
    args = parser.parse_args()
    try:
        package = load_package(args.package, expected_digest=args.expected_digest)
    except PackageError as exc:
        parser.exit(2, f"Package rejected: {exc}\n")
    print(json.dumps({"engine_version": ENGINE_VERSION, "module_id": package.module_id,
                      "module_version": package.module_version, "digest": package.digest,
                      "capabilities": sorted(package.capabilities)}, indent=2))


if __name__ == "__main__":
    main()
