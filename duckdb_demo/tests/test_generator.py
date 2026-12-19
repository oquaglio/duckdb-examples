import hashlib
from pathlib import Path

import duckdb
from conftest import generate


def digest(root: Path) -> str:
    result = hashlib.sha256()
    for path in sorted(root.rglob("*")):
        if path.is_file():
            result.update(str(path.relative_to(root)).encode())
            result.update(path.read_bytes())
    return result.hexdigest()


def test_same_seed_gives_identical_files(tmp_path):
    for name in ("a", "b"):
        (tmp_path / name).mkdir()
        generate(tmp_path / name, scale="0.01")
    assert digest(tmp_path / "a/data/raw") == digest(tmp_path / "b/data/raw")
    assert digest(tmp_path / "a/data/clean") == digest(tmp_path / "b/data/clean")


def test_manifest_matches_the_clean_files(workspace):
    for table, rows in workspace.manifest["rows"].items():
        path = workspace.path / f"data/clean/{table}.parquet"
        assert duckdb.execute("SELECT count(*) FROM read_parquet($1)", [str(path)]).fetchone() == (
            rows,
        )


def test_every_kind_of_defect_is_present(workspace):
    assert all(count > 0 for count in workspace.manifest["defects"].values())
