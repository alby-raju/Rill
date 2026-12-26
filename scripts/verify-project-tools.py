"""Exercise the read-only project commands using only a private temporary directory."""

import argparse
import json
import subprocess
import tempfile
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, required=True)
    cli = parser.parse_args().cli.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="rill project ") as directory:
        root = Path(directory)
        before = root / "before example.json"
        after = root / "after ☕.json"
        document = {
            "info": {
                "schema": "https://schema.getpostman.com/json/collection/v2.1.0/collection.json"
            },
            "item": [
                {
                    "name": "PRIVATE EXAMPLE",
                    "request": {"method": "GET", "url": "https://example.invalid/PRIVATE"},
                }
            ],
        }
        before.write_text(json.dumps(document, indent=2), encoding="utf-8")
        document["item"][0]["request"]["method"] = "POST"
        after.write_text(json.dumps(document), encoding="utf-8")
        snapshot = {p: p.read_bytes() for p in root.iterdir()}

        def invoke(*args, code=0):
            result = subprocess.run(
                [cli, *args, "--json"], cwd=root, capture_output=True, timeout=15
            )
            assert result.returncode == code, (result.returncode, result.stderr)
            assert b"PRIVATE" not in result.stdout + result.stderr
            if code != 2:
                return json.loads(result.stdout)
            return None

        assert invoke("project-inspect", before)["requests"] == 1
        diff = invoke("project-diff", before, after, code=4)
        assert diff["changed"] and diff["findings"][0]["fields"] == ["method"]
        assert diff["findings"][0]["before"]["line"] == 6
        assert not invoke("project-diff", after, after)["changed"]
        invoke("project-inspect", root / "missing.json", code=2)
        assert snapshot == {p: p.read_bytes() for p in root.iterdir()}
        print("PASS project discovery, UTF-8, spaces, read-only comparison, redaction and exits")


if __name__ == "__main__":
    main()
