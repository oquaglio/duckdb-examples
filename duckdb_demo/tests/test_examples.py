import duckdb
import pytest
from conftest import example_params


@pytest.mark.parametrize("path", example_params())
def test_example_runs(workspace, path):
    result = workspace.example(path)
    assert result.returncode == 0, result.stdout[-2000:] + result.stderr[-2000:]


def test_rejected_lines_are_all_found(workspace):
    result = workspace.example("examples/03_files/02_rejects.sql")
    assert result.returncode == 0, result.stderr
    rejects = workspace.path / "data/out/03/customer_rejects.csv"
    lines = duckdb.execute(f"SELECT count(DISTINCT line) FROM '{rejects}'").fetchone()[0]
    assert lines == workspace.manifest["defects"]["customers_malformed_lines"] == 25


def test_cleaning_restores_the_original_customers(workspace):
    result = workspace.example("examples/05_transformations/01_cleaning.sql")
    assert result.returncode == 0, result.stderr
    cleaned = workspace.path / "data/out/05/customers.parquet"
    original = workspace.path / "data/clean/customers.parquet"
    rows, ids, no_email, no_date = duckdb.execute(
        "SELECT count(*), count(DISTINCT customer_id), count(*) - count(email), "
        f"count(*) - count(signup_date) FROM '{cleaned}'"
    ).fetchone()
    assert rows == ids == workspace.manifest["rows"]["customers"]
    assert no_email == workspace.manifest["defects"]["customers_missing_email"]
    assert no_date == workspace.manifest["defects"]["customers_bad_signup_date"]
    columns = "customer_id, name, city, country, segment, updated_at"
    different = duckdb.execute(
        f"SELECT count(*) FROM (SELECT {columns} FROM '{original}' "
        f"EXCEPT SELECT {columns} FROM '{cleaned}')"
    ).fetchone()
    assert different == (0,)


def test_scd2_has_one_current_row_per_customer(workspace):
    result = workspace.example("examples/05_transformations/06_scd2.sql")
    assert result.returncode == 0, result.stderr
    dimension = workspace.path / "data/out/05/dim_customer.parquet"
    current, customers, versions = duckdb.execute(
        "SELECT count(*) FILTER (is_current), count(DISTINCT customer_id), count(*) "
        f"FROM '{dimension}'"
    ).fetchone()
    assert current == customers == workspace.manifest["rows"]["customers"]
    assert versions > customers


def test_failed_quality_check_stops_the_run(workspace):
    result = workspace.example("examples/05_transformations/failing/quality_check_fails.sql")
    assert result.returncode != 0
    assert "Check failed: order_id is unique" in result.stderr
    assert "never reached" not in result.stdout


def test_sorting_lets_a_filter_skip_row_groups(tmp_path):
    con = duckdb.connect()
    con.execute("CREATE TABLE t AS SELECT range AS id, hash(range) % 1000 AS k FROM range(100000)")
    may_match = {}
    for name, order in {"unsorted": "id", "sorted": "k"}.items():
        path = tmp_path / f"{name}.parquet"
        con.execute(f"COPY (FROM t ORDER BY {order}) TO '{path}' (ROW_GROUP_SIZE 10000)")
        may_match[name] = con.execute(
            "SELECT count(*) FILTER (500 BETWEEN stats_min_value::INT AND stats_max_value::INT) "
            "FROM parquet_metadata($1) WHERE path_in_schema = 'k'",
            [str(path)],
        ).fetchone()[0]
    assert may_match["unsorted"] >= 10
    assert may_match["sorted"] <= 2
