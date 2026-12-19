# Learn DuckDB by running it

A hands-on guide to DuckDB 2.0 for engineers who already know SQL and Python. It covers what is specific to DuckDB, goes deepest on Parquet and data transformation, and compares with Snowflake where that helps.

Every command in these docs has been run, and every output shown is real. Timings come from one machine (20 threads, WSL2) and will vary on yours.

## How this project works

DuckDB is a fast analytics database that runs inside your own process, like SQLite, with no server. This project is a course in 12 modules. Each has a docs page to read and small scripts to run.

1. **`just setup`** builds a Docker image with Python, `uv` and DuckDB, then generates data for a made-up online shop: customers, products, orders, order items and website events.
2. **`just run 04`** starts a temporary container, runs that module's scripts in order, prints the results, and removes the container.
3. **Your files stay put.** The project directory is mounted into the container, so you can edit a script and run it again without rebuilding. Whatever the scripts write goes in `data/out/`.

DuckDB generates the shop data itself, with the SQL in `generator/`. There is a clean copy and a deliberately messy one, so you can practise both querying data and fixing it. [The dataset](dataset.md) page describes both.

Only modules 08 and 09 need extra services: a local Postgres and a local S3 store. `just run` starts them for you, and `just down` stops them and discards their data.

## Set up

You need Docker (with Compose) and [`just`](https://just.systems). Nothing else is installed on your machine.

```sh
just setup
```

This creates `.env`, builds the image, and generates about 900 MB of data in `data/`. Then:

```sh
just run 01
```

Run `just` on its own to list every command. The ones you'll use most:

| Command | What it does |
|---|---|
| `just run 04` | Run a whole module |
| `just example examples/04_parquet/01_anatomy.sql` | Run one file |
| `just sql` | Open the DuckDB CLI in memory; add a path to open a database |
| `just up`, `just down` | Start and stop Postgres and the S3 store, for modules 08 and 09 |
| `just pipeline` | Run the capstone |
| `just test`, `just test-integration` | Run the tests, without and with the services |
| `just clean` | Delete `data/`, after asking |
| `just nuke` | Remove all of this project's containers, networks, volumes and images, after asking; `just setup` rebuilds |

`just test-integration` writes small test tables to the same local Postgres and S3 store that the examples use. Run `just run 08` or `just run 09` again afterwards if you want the full-size data back.

## Learning path

| # | Module | What it's about |
|---|---|---|
| 01 | [Basics](01-basics.md) | Using the CLI, and querying files directly as if they were tables |
| 02 | [Friendly SQL](02-friendly-sql.md) | DuckDB's shortcuts that make SQL shorter, used everywhere else |
| 03 | [Reading and writing files](03-files.md) | Reading messy CSV and JSON, handling bad rows, reading many files, writing with `COPY` |
| 04 | [**Parquet in depth**](04-parquet.md) | Why Parquet is fast, and how sorting, compression, partitions and file size affect it |
| 05 | [**Transformations**](05-transformations.md) | Cleaning, nested data, upserts, loading only what's new, tracking history (SCD2), quality checks |
| 06 | [Analytical SQL](06-analytical-sql.md) | Running totals, matching rows by nearest time (`ASOF JOIN`), pivots, sampling |
| 07 | [Python](07-python.md) | Using DuckDB with pandas, Polars and Arrow, your own functions, large results |
| 08 | [Federation](08-federation.md) | Extensions, and joining Postgres, SQLite and files in one query |
| 09 | [Object storage and lakes](09-object-storage-lakes.md) | Working with S3 and the table formats DuckLake, Iceberg and Delta |
| 10 | [Performance and operations](10-performance-operations.md) | Reading query plans, memory limits, indexes, concurrency |
| 11 | [Specialised features](11-specialised.md) | Text, vector (similarity) and spatial search |
| 12 | [Capstone](12-capstone.md) | A full pipeline: raw files to cleaned data to business summaries (bronze, silver, gold) |

Work through 01 to 05 in order. After that, 06 to 11 can be taken in any order. 12 builds on 03, 04 and 05. If you know Snowflake and mostly build pipelines, 04, 05 and 12 are likely to be the most useful.

Also useful: the [cheatsheet](cheatsheet.md), and a description of [the dataset and its planted defects](dataset.md).

## When to use DuckDB, and when not to

**Good fits:** analytics on files up to hundreds of gigabytes, data pipelines on one machine, fast local development against production-shaped data, and analytics embedded in an application.

**Poor fits:** many processes writing at once, transactional workloads of small reads and writes, data that needs a cluster, and central governance with users and roles. Snowflake or Postgres suits those better, and DuckDB works well alongside both.

## Troubleshooting

**"No files found that match the pattern ..." when running an example.** The dataset hasn't been generated, or `just clean` deleted it. Run `just generate`.

### WSL2 mount point

> **Note:** this applies only to my specific WSL2 setup, where the Docker daemon runs in a different WSL distro from the code. If your daemon shares your filesystem, skip this and leave `PROJECT_DIR=.` in `.env`.

**Symptom:** `just setup` fails with "The Docker daemon can't see ...", or other commands fail because the bind source path doesn't exist.

The daemon can't see this distro's disk, but all distros share `/mnt/wsl`. So bind-mount your code directory there, under the distro's name (WSL sets `WSL_DISTRO_NAME`):

```text
sudo mkdir -p "/mnt/wsl/code/$WSL_DISTRO_NAME"
sudo mount --bind <code-dir> "/mnt/wsl/code/$WSL_DISTRO_NAME"
```

Then set `PROJECT_DIR` in `.env` to the project's path under that mount, where `<path-to-project>` is relative to `<code-dir>`:

```text
PROJECT_DIR=/mnt/wsl/code/${WSL_DISTRO_NAME}/<path-to-project>
```

`just setup` looks for such a mount and sets `PROJECT_DIR` for you, with the distro name written out. Set it by hand if you skip setup, or if the mount or the project has moved.

`/mnt/wsl` is emptied when WSL restarts, so the mount has to be recreated then, for example from `/etc/fstab`.

### Other problems

**A port is already in use.** Change `POSTGRES_PORT`, `S3_PORT` or `ICEBERG_PORT` in `.env`. They're only published on `127.0.0.1`.

**It's too slow, or the disk is full.** Lower `SCALE` in `.env` and run `just generate`. Your output will then differ from the docs. A full run of every module uses about 3.5 GB in `data/`.

**You changed `pyproject.toml`.** Run `just lock`, then `just build`.

## Security

The credentials in `.env.example` are throwaway values for local containers. `.env` is ignored by git. Don't reuse the values, and don't put real ones in the examples.
