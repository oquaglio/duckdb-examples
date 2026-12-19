import hashlib

import duckdb
import pytest
from conftest import Workspace, generate

MONTHS = [f"{year}-{month:02}" for year in (2024, 2025) for month in range(1, 13)]


@pytest.fixture
def shop(tmp_path) -> Workspace:
    """A workspace of its own, because these tests change the source files."""
    generate(tmp_path)
    return Workspace(tmp_path)


def published(shop: Workspace) -> dict[str, str]:
    """Hash every silver and gold file."""
    out = shop.path / "data/out/12"
    return {
        str(path.relative_to(out)): hashlib.sha256(path.read_bytes()).hexdigest()
        for layer in ("silver", "gold")
        for path in sorted((out / layer).rglob("*.parquet"))
    }


def test_first_run_counts_and_layout(shop):
    result = shop.pipeline()
    assert result.returncode == 0, result.stderr
    silver = shop.path / "data/out/12/silver"
    rows, defects = shop.manifest["rows"], shop.manifest["defects"]
    expected = {
        "customers.parquet": rows["customers"],
        "products.parquet": rows["products"],
        "orders/*/*.parquet": rows["orders"],
        "order_items/*/*.parquet": rows["order_items"] - defects["order_items_bad_quantity"],
        "events/*/*.parquet": rows["events"],
    }
    for files, count in expected.items():
        assert duckdb.execute(f"SELECT count(*) FROM '{silver}/{files}'").fetchone() == (count,)
    for table in ("orders", "order_items", "events"):
        partitions = sorted(path.name for path in (silver / table).iterdir())
        assert partitions == [f"month={month}" for month in MONTHS]


def test_second_run_changes_nothing(shop):
    assert shop.pipeline().returncode == 0
    before = published(shop)
    second = shop.pipeline()
    assert "Nothing to do" in second.stdout
    assert published(shop) == before


def test_incremental_runs_match_a_full_run(shop):
    for month in ("2025-09", "2025-10", "2025-12"):
        result = shop.pipeline("--through", month)
        assert result.returncode == 0, result.stderr
    incremental = published(shop)
    assert shop.pipeline("--full").returncode == 0
    assert published(shop) == incremental


def test_lost_state_is_repaired_by_rerunning(shop):
    assert shop.pipeline().returncode == 0
    before = published(shop)
    (shop.path / "data/out/12/state.json").unlink()
    next((shop.path / "data/out/12/silver/orders/month=2024-05").iterdir()).unlink()
    assert shop.pipeline().returncode == 0
    assert published(shop) == before


def test_bad_data_is_not_published(shop):
    assert shop.pipeline().returncode == 0
    before = published(shop)
    products = shop.path / "data/raw/products.csv"
    products.write_text(products.read_text() + "1,Duplicate id,Toys,10.00,5.00,\n")
    result = shop.pipeline()
    assert result.returncode != 0
    assert "products: id is unique (1 bad rows)" in result.stderr
    assert published(shop) == before
