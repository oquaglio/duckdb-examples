# 12. Capstone

**You'll learn:** how the pieces fit together in a bronze, silver and gold pipeline that you can rerun safely, run incrementally, and trust to stop on bad data.

**Before you start:** run `just setup` once if you haven't ([details](README.md#set-up)). If `data/` is missing, run `just generate`.

```sh
just pipeline
```

`just run 12` does the same.

## The design

```text
data/raw  ->  bronze  ->  silver  ->  gold
CSV, JSON     as received, Typed, clean, one    Small tables that
              as Parquet   row per key, by      answer questions
                           month
```

| File | Contents |
|---|---|
| `pipeline.py` | Finds new files, runs the SQL, publishes the results |
| `silver.sql` | All cleaning rules, as views over bronze |
| `gold.sql` | The business questions, as views over silver |
| `silver_checks.sql`, `gold_checks.sql` | One row per check, with a count of bad rows |

The logic is in SQL views, and Python only decides what to run. So you can open `just sql`, load `silver.sql`, and query any step.

There's no database file. Every layer is Parquet, and DuckDB is only the engine. That's the pattern you'd use on S3 with Lambda or ECS.

## Run it in stages

Start from nothing, as if it were the end of October 2025:

```sh
just pipeline --full --through 2025-10
```

```text
Bronze: landing 72 of 72 source files
  5,981,644 rows landed, 20 lines rejected
Silver: rebuilding 22 months
  11 checks passed
Gold: rebuilding
  4 checks passed
Done in 8.8s

Latest month, by channel
┌─────────┬─────────┬────────┬───────────────┐
│  month  │ channel │ orders │    revenue    │
│ varchar │ varchar │ int64  │ decimal(38,2) │
├─────────┼─────────┼────────┼───────────────┤
│ 2025-10 │ app     │  22845 │    7487043.87 │
│ 2025-10 │ web     │  14899 │    4910382.40 │
│ 2025-10 │ store   │   7300 │    2429835.10 │
└─────────┴─────────┴────────┴───────────────┘

Margin by category, all months
┌──────────┬───────────────┬────────────┐
│ category │    revenue    │ margin_pct │
│ varchar  │ decimal(38,2) │   double   │
├──────────┼───────────────┼────────────┤
│ Outdoor  │   42036110.34 │       45.4 │
│ Toys     │   38373553.01 │       45.3 │
│ Audio    │   43760957.67 │       45.2 │
│ Garden   │   46613326.35 │       44.7 │
│ Books    │   42820231.46 │       44.7 │
│ Kitchen  │   41736507.15 │       44.0 │
└──────────┴───────────────┴────────────┘
```

Now November arrives:

```sh
just pipeline --through 2025-11
```

```text
Bronze: landing 4 of 76 source files
  331,348 rows landed, 0 lines rejected
Silver: rebuilding 2 months
  11 checks passed
Gold: rebuilding
  4 checks passed
Done in 2.1s
... (trimmed)
```

It landed 4 new files, but rebuilt **2 months**: November's orders file also holds late orders and returns from October.

Then December, and everything else:

```sh
just pipeline
```

Run it once more, and there's nothing to do:

```sh
just pipeline
```

```text
Nothing to do: all 80 source files are already processed
```

## How it stays correct

### Only new files are read

`state.json` records the size and modification time of every file processed. A changed file counts as new. Tracking files avoids the watermark trap in [module 05](05-transformations.md): a row can be as late as it likes and still be picked up, because its file is new.

### Whole months are replaced

For each month that new files touch, silver is rebuilt from **all** of bronze for that month, then swapped in. Nothing is appended, so running twice can't duplicate rows. This is the "replace one partition" pattern from [module 04](04-parquet.md).

### Check, then publish

Each layer is written to `_staging`, checked, and only then moved into place. If a check fails, the previous version stays as it was:

```text
silver checks failed, nothing published: products: id is unique (1 bad rows)
```

### State is written last

If a run dies at any point, the state still says those files are unprocessed, so the next run does them again.

### The same input gives the same bytes

Every file is written in a fixed order. The tests build the layers incrementally and from scratch, and compare them **file by file, byte for byte**.

## Decisions worth noticing

- **Bronze keeps text as text.** If a cleaning rule turns out to be wrong, you can fix it and rebuild without going back to the source.
- **Rejected lines are saved** in `bronze/_rejects`. A file with more than 1% rejected stops the run.
- **Some checks have a tolerance.** In an early version, "every item has an order" allowed no exceptions, and it failed on the October run: 644 items belonged to orders that only arrive in November's file. The check was right about the data and wrong about the business.
- **Orders from unknown customers are kept** and shown under `Unknown`. Dropping them would make revenue wrong.
- **Gold is rebuilt in full**, because it's quick. Incremental logic there would add risk for no gain.

**Limits:** the swap is atomic for each file or partition, not for the whole set, so a reader could briefly see October updated and November not. It also assumes one run at a time. DuckLake or Iceberg would solve both ([module 09](09-object-storage-lakes.md)).

## Look at the results

```sh
just sql
```

```text
D FROM 'data/out/12/gold/monthly_revenue.parquet' LIMIT 5;
D FROM 'data/out/12/gold/customer_value.parquet' ORDER BY revenue DESC LIMIT 5;
D .read examples/12_capstone/silver.sql
D SELECT * FROM silver_orders WHERE month = '2025-06' LIMIT 5;
```

## Exercises

1. Break it: add a duplicate product to `data/raw/products.csv`, run the pipeline, and confirm nothing was published. Then restore the data with `just generate`.
2. Which 2025 month had the best conversion from sessions to purchases?
3. Add a gold table showing revenue by country. What else needs to change?

<details>
<summary>Solutions</summary>

**1.** Append a line such as `1,Duplicate,Toys,10.00,5.00,` to the file. The run stops with `products: id is unique (1 bad rows)`, and the files in `silver` and `gold` keep their old timestamps.

**2.**

```sql
SELECT month, round(100 * purchased / sessions, 2) AS conversion_pct
FROM 'data/out/12/gold/session_funnel.parquet'
WHERE month >= '2025-01'
ORDER BY conversion_pct DESC
LIMIT 3;
```

**3.** Add this view to `gold.sql`, add `country_revenue` to `GOLD` in `pipeline.py`, and add a check that its total matches silver. Run with `--full`, because an ordinary run has nothing to do when no source file has changed. That's a real weakness of this design: it tracks changes in data, not in code.

```text
CREATE OR REPLACE VIEW gold_country_revenue AS
SELECT s.month, coalesce(c.country, 'Unknown') AS country, sum(s.revenue) AS revenue
FROM sales s LEFT JOIN 'data/out/12/silver/customers.parquet' c USING (customer_id)
GROUP BY ALL
ORDER BY ALL;
```

</details>

**Official docs:** [Partitioned writes](https://duckdb.org/docs/stable/data/partitioning/partitioned_writes) · [COPY](https://duckdb.org/docs/stable/sql/statements/copy) · [Performance guide](https://duckdb.org/docs/stable/guides/performance/overview)

Back to the [index](README.md), or keep the [cheatsheet](cheatsheet.md) handy.
