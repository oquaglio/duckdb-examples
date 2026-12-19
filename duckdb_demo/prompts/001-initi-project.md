# Build a DuckDB learning project

Build a Docker Compose based project in `duckdb_demo/` that teaches me DuckDB hands-on, from first query to realistic data pipelines. My main interest is **data transformation, especially Parquet**, so go deepest there.

I'm an experienced engineer (Python, SQL, AWS, Snowflake) but new to DuckDB. Skip generic SQL basics. Explain what is specific to DuckDB: how it works, why it's fast, and when not to use it. Compare with Snowflake where that helps.

The two deliverables matter equally:

1. A runnable project where every feature has a working example.
2. A learning guide in `docs/` that walks me through those examples in order, with every command to run.

## Tooling

- **Docker Compose** runs everything. The host needs only Docker and `just`.
- **just** is the only command interface. No Makefile, no wrapper shell scripts.
- **uv** manages Python inside the container: `pyproject.toml`, `uv.lock`, `uv sync --locked`, `uv run`. No pip, poetry or conda.
- Install the DuckDB CLI through uv as well (the `duckdb-cli` PyPI package), at the same version as the `duckdb` Python package.
- Use the current stable DuckDB release. Check the version and syntax against the official docs (https://duckdb.org/docs/stable/) rather than relying on memory. Pin versions and image tags; don't use `latest`.

## Services

| Service | Purpose | Starts |
|---|---|---|
| `duckdb` | Python + uv + DuckDB CLI; runs all examples | on demand |
| `postgres` | Source for the federation module | `integrations` profile |
| S3-compatible store | Remote Parquet and data lake modules | `integrations` profile |

- DuckDB is an in-process library, not a server. Don't present the container as a database server, and explain this in the first doc.
- Choose an S3-compatible store with a maintained image. Check its status first: don't assume MinIO's community image is still published.
- Only modules 08 and 09 may need the `integrations` profile.
- Add healthchecks, and wait for healthy services before running integration examples.
- Bind-mount the project so that I can edit SQL and rerun without rebuilding. Run as a non-root user, with output files owned by my host user (I'm on WSL2).
- Keep the virtualenv outside the bind mount so the mount doesn't hide it.
- Publish ports on `127.0.0.1` only. Put throwaway local credentials in `.env.example`, and gitignore `.env`.

## Dataset

Write a deterministic (seeded) generator for a small e-commerce domain: `customers`, `products`, `orders`, `order_items` and `events`.

- Produce CSV, newline-delimited JSON (with nested fields in `events`) and Parquet.
- Make the scale configurable. The default should generate in under a minute yet be large enough (millions of rows in the biggest table) for performance differences to show.
- Plant realistic defects for the cleaning module: duplicates, nulls, inconsistent casing, mixed date formats, malformed CSV rows and late-arriving updates. Document each one.
- Gitignore generated data.

## Curriculum

Each module gets one numbered doc and one matching examples directory, and runs with `just run <module>`. Prefer SQL files; use Python where the Python API is the subject. Order the material so that each module builds on earlier ones.

| # | Module | Cover |
|---|---|---|
| 01 | Basics | CLI and dot commands, in-memory vs. persistent databases, querying files directly, `DESCRIBE`, `SUMMARIZE`, data types |
| 02 | Friendly SQL | `FROM`-first, `SELECT * EXCLUDE/REPLACE/RENAME`, `COLUMNS()`, `GROUP BY ALL`, `ORDER BY ALL`, `QUALIFY`, reusable aliases, function chaining, macros |
| 03 | Reading and writing files | CSV sniffing and overrides, rejected rows, JSON, globs, `union_by_name`, `filename`, `COPY`, `read_text` |
| 04 | **Parquet in depth** | See below |
| 05 | **Transformations** | See below |
| 06 | Analytical SQL | Window functions, `ASOF JOIN`, `PIVOT`/`UNPIVOT`, `GROUPING SETS`, `LATERAL`, recursive CTEs, sampling, approximate aggregates |
| 07 | Python | Relational API, pandas/Polars/Arrow interchange, querying dataframes by name, Python UDFs, parameters, streaming large results |
| 08 | Federation | Extensions, `ATTACH` for Postgres and SQLite, cross-database joins, Postgres to Parquet export |
| 09 | Object storage and lakes | `httpfs`, the secrets manager, partitioned Parquet on S3, DuckLake, Iceberg and Delta |
| 10 | Performance and operations | `EXPLAIN ANALYZE`, profiling, memory limits, spilling to disk, threads, indexes, transactions, the concurrency model, `EXPORT DATABASE` |
| 11 | Specialised features | Full-text search, vector similarity search, spatial; short examples, each with its maturity status |
| 12 | Capstone | See below |

### Module 04: Parquet in depth

- File anatomy: row groups, column chunks, statistics, encodings. Inspect real files with `parquet_metadata`, `parquet_schema`, `parquet_file_metadata` and `parquet_kv_metadata`.
- Projection and filter pushdown, shown with `EXPLAIN ANALYZE`.
- How sorting before writing affects row group pruning, measured on the same data sorted and unsorted.
- Compression (snappy, zstd, gzip, uncompressed) and row group size, compared by file size and by read and write time.
- Hive partitioning: partitioned writes, partition pruning, overwrite and append behaviour, and choosing a partition key.
- The small files problem, and compacting many files into fewer.
- Schema evolution: added, missing, reordered and retyped columns across files.
- Nested types in Parquet, custom key-value metadata, and encryption.
- CSV vs. JSON vs. Parquet vs. native DuckDB tables on the same queries.

### Module 05: Transformations

- Cleaning: `TRY_CAST`, date parsing, string normalisation, null handling, deduplication with `QUALIFY`.
- Nested data: `STRUCT`, `LIST`, `MAP`, `UNNEST`, lambdas and list functions; flattening JSON and building nested output.
- Reshaping wide to long and back.
- Loading: `CREATE TABLE AS`, `INSERT ... ON CONFLICT`, `MERGE INTO`, and incremental loads using a watermark.
- Slowly changing dimensions, type 2.
- Data quality checks that fail the run when violated.
- File-to-file transformation with `COPY (SELECT ...) TO`, with no tables created, including an input larger than the configured memory limit.

### Module 12: Capstone

Build a bronze, silver and gold pipeline:

- Bronze: the raw CSV and JSON landed as Parquet.
- Silver: cleaned, typed, deduplicated and partitioned Parquet.
- Gold: aggregate tables that answer a few business questions.

It must be idempotent, support incremental runs, and run its data quality checks between layers.

## The learning guide

Create `docs/README.md` as the index, with the learning path and setup steps, then one doc per module (`docs/01-basics.md` and so on). In each module doc:

- Start with what I'll learn and the command that runs the whole module.
- For each feature, give the concept, the exact command, real output (trimmed if long) and an explanation of what happened and why it matters.
- Show how to run each example on its own and how to try it interactively in the CLI.
- Point out gotchas, and differences from Snowflake or Postgres where they matter.
- End with two or three exercises, with solutions in a collapsed `<details>` block, and a link to the official docs.

Docs must match the code. Paste output from actual runs; never invent output or timings. State that timings come from one machine and will vary.

Also add `docs/cheatsheet.md` with the most useful commands and syntax on one page.

## just recipes

`just` with no arguments lists all recipes, each with a description. Include at least:

- `just setup`: create `.env` if missing, build the image and generate data
- `just sql [db]`: open the DuckDB CLI
- `just run <module>`: run one module, e.g. `just run 04`
- `just example <path>`: run a single example file
- `just up` / `just down`: start and stop the integration services
- `just pipeline`: run the capstone
- `just test`, `just lint`, `just fmt`
- `just clean`: remove generated data only, after confirmation

## Quality

- Tests with pytest: each module runs cleanly, and key results are asserted (row counts after deduplication, pipeline idempotency, partition layout). Keep integration tests separately selectable.
- Lint and format Python with `ruff`, run through uv.
- Keep examples short and commented with the reason for a step, not a restatement of it. Avoid frameworks and abstractions that hide the DuckDB code.

## How to work

1. Show me a brief plan first: directory layout, service choices, versions, and anything above that is outdated or that you'd change. Wait for my approval.
2. Build the foundation (Compose, justfile, data generator, module 01 and its doc) and verify it end to end.
3. Add the remaining modules in order. Run each one, and write its doc from the real output before starting the next.
4. If a feature is experimental, unavailable or doesn't work in this setup, say so in the doc. Don't drop it silently or fake it.
5. Don't commit or push. Suggest conventional commit messages at sensible checkpoints.

## Done when

- From a clean copy of the project, `just setup` followed by `just run 01` works with only Docker and `just` installed.
- Every module runs through `just`, and `just test` and `just lint` pass. Report the actual results.
- Every command in `docs/` has been run as written.
- Running `just pipeline` twice in a row gives the same result as running it once.
