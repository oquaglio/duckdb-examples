"""Tests run in a temporary workspace with a small dataset, so they never touch data/."""

import json
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).parent.parent
SCALE = "0.02"


class Workspace:
    def __init__(self, path: Path) -> None:
        self.path = path
        self.manifest = json.loads((path / "data/manifest.json").read_text())

    def run(self, *command: str, stdin: str | None = None) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            command, cwd=self.path, input=stdin, capture_output=True, text=True, check=False
        )

    def example(self, path: str) -> subprocess.CompletedProcess[str]:
        if path.endswith(".sql"):
            return self.run("duckdb", "-f", path)
        return self.run(sys.executable, path)

    def pipeline(self, *args: str) -> subprocess.CompletedProcess[str]:
        return self.run(sys.executable, "examples/12_capstone/pipeline.py", *args)


def generate(path: Path, scale: str = SCALE) -> None:
    for name in ("examples", "generator"):
        (path / name).symlink_to(ROOT / name)
    subprocess.run(
        [sys.executable, "-m", "generator.generate", "--scale", scale], cwd=path, check=True
    )


@pytest.fixture(scope="session")
def workspace(tmp_path_factory: pytest.TempPathFactory) -> Workspace:
    path = tmp_path_factory.mktemp("workspace")
    generate(path)
    return Workspace(path)


def example_params() -> list:
    """One test per numbered example file. Modules 08 and 09 need the services."""
    params = []
    for path in sorted((ROOT / "examples").glob("*/[0-9]*.*")):
        module = path.parent.name[:2]
        marks = [pytest.mark.integration] if module in ("08", "09") else []
        params.append(pytest.param(str(path.relative_to(ROOT)), id=path.stem, marks=marks))
    return params
