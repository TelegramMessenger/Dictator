"""Build and test the embedded Rust service against a local tinyasr checkout.

Run with Rust on PATH: python3 Tests/tinyasr_service_test.py /path/to/tinyasr
Run once per upstream revision (both HarnessPlugins.tinyasrCommit and latest).
No models, VM, Telegram checkout, or network access are needed.
"""

import os
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
import textwrap


root = Path(__file__).resolve().parent.parent
upstream = Path(sys.argv[1]).resolve()
plugin = (root / "Sources/HarnessCore/TinyAsrPlugin.swift").read_text()


def embedded(name):
    match = re.search(r"static let " + name + r' = #"""\n(.*?)\n    """#', plugin, re.S)
    if match is None:
        raise ValueError(f"Missing embedded source: {name}")
    return textwrap.dedent(match[1])


# Use the installer's API detection, rather than duplicating its decision in the test.
flags = subprocess.check_output(
    ["bash", "-eu", "-c", embedded("tinyasrEventFlags") + '\nprintf "%s" "$RUSTFLAGS"'],
    cwd=upstream, text=True,
)
with TemporaryDirectory(prefix="tinyasr-service-test-") as folder:
    package = Path(folder)
    (package / "src").mkdir()
    (package / "tinyasr").symlink_to(upstream, target_is_directory=True)
    manifest = embedded("tinyasrManifest").replace('path = "../repo"', 'path = "tinyasr"')
    (package / "Cargo.toml").write_text(manifest)
    tests = (root / "Tests/tinyasr_transcript_tests.rs").read_text()
    (package / "src/main.rs").write_text(embedded("tinyasrService") + "\n" + tests)
    env = dict(os.environ, RUSTFLAGS=flags)
    subprocess.run(["cargo", "test", "--offline", "--manifest-path", str(package / "Cargo.toml")],
                   env=env, check=True)
