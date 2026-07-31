# Cataloging a Weather Dataset with AWS Glue

**Module:** Data Processing & Feature Engineering: Data Ingestion & Data Transformation
---

## 1. Architecture

```
Local machine (CSV prep / cleaning)
        │  upload
        ▼
Amazon S3  (raw/weather/, raw/weather-clean/)
        │  crawl
        ▼
AWS Glue Crawler  (weather-crawler-areej)
        │  infers schema, writes metadata
        ▼
AWS Glue Data Catalog  (weather_db_areej.wx_weather, wx_weather_clean)
        │  query
        ▼
Amazon Athena  (SELECT ... verification)
```


---

## 2. Dataset

**Source:** [egecandrsn/weatherdata](https://huggingface.co/datasets/egecandrsn/weatherdata), daily weather observations for Ankara, Turkey, 2016-04-01 to 2022-04-01.

| | |
|---|---|
| File | `weatherdatafinal.csv` |
| Rows | 3,292 data rows + 1 header |
| Columns | 33 |
| Column types present | text, date, float, integer | 


Three columns — `stations`, `conditions`, `preciptype`, contain **commas
inside the field value** (e.g. `stations` is a pipe of ground-station IDs,
`conditions` is sometimes `"Rain, Partially cloudy"`). A CSV can only carry an
embedded comma by quoting the field:

```
...,"Rain, Partially cloudy",...
...,"17129099999,17130099999,LTAC",...
```

This single fact is the reason two tables were built instead of one, it
determines which SerDe Glue picks, and that had a real, visible consequence in
Athena.

### Two versions uploaded

| S3 prefix | File | Content |
|---|---|---|
| `raw/weather/` | `weatherdatafinal.csv` | Original, as downloaded — quoted fields |
| `raw/weather-clean/` | `weather_clean.csv` | Same data, commas inside `stations`/`conditions`/`preciptype` replaced with `\|` / `; ` so no quoting is needed |

The transform strips
quote characters and substitutes in-field commas. Row count,
column count, and every numeric value are identical between the two files.

---

## 3. S3 layout

![S3 raw/ prefix with weather/ and weather-clean/ folders](ss/Screenshot%202026-07-31%20162908.png)

```
s3://week4-task1-areej/raw/weather/weatherdatafinal.csv
s3://week4-task1-areej/raw/weather-clean/weather_clean.csv
s3://week4-task1-areej/athena-results/                 
```

**Why a dedicated prefix per dataset, not the bucket root:** Glue crawlers
infer one table per S3 "folder," and scope of the IAM grant below is a prefix,
not the whole bucket. Keeping `athena-results/` completely separate from
`raw/` matters specifically: if Athena's output ever landed inside a `raw/*`
prefix, the next crawler run would try to catalog its own query results as
new data.

---

## 4. IAM role: least privilege, not a managed admin policy

**Role:** `AWSGlueCrawlerRole-WeatherDataset-areej`
**Trust policy:** `glue.amazonaws.com`
**Managed policy attached:** `AWSGlueServiceRole` (AWS-managed, grants the
generic Glue-service permissions the crawler needs to write to the Data
Catalog, plus some account-wide S3 list/describe calls)
**Inline policy:** `S3ReadWeatherPrefixes-areej`, scoped to only this
bucket's two prefixes:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ListScopedPrefixes",
      "Effect": "Allow",
      "Action": "s3:ListBucket",
      "Resource": "arn:aws:s3:::week4-task1-areej",
      "Condition": {
        "StringLike": {
          "s3:prefix": ["raw/weather/*", "raw/weather-clean/*"]
        }
      }
    },
    {
      "Sid": "ReadObjects",
      "Effect": "Allow",
      "Action": "s3:GetObject",
      "Resource": [
        "arn:aws:s3:::week4-task1-areej/raw/weather/*",
        "arn:aws:s3:::week4-task1-areej/raw/weather-clean/*"
      ]
    }
  ]
}
```

![IAM role summary — AWSGlueCrawlerRole-WeatherDataset-areej with 2 attached policies](ss/Screenshot%202026-07-31%20200347.png)

**Why split into two statements:** `s3:ListBucket` is a bucket-level
permission (it lists what objects exist) and only accepts a bucket ARN;
`s3:GetObject` is an object-level permission and only accepts an object ARN.
A single statement mixing both action types against a bucket ARN silently
grants nothing for `GetObject`. The `s3:prefix` condition on the list
statement further restricts *which* keys can even be listed, so the role
can't enumerate the rest of the bucket even though it can list-and-read these
two prefixes.

---

## 5. Glue Data Catalog: database and classifier

**Database:** `weather_db_areej` the container the crawler writes tables
into.

**Custom classifier:** `weather-clean-csv-areej` (type CSV, delimiter `,`,
quote `"`, **Column headings: Has headings**) added because Glue's built-in
classifier only detects a header row when the header's values are strings
*and* differ in type from the row below. This file's header (`name`,
`datetime`, `tempmax`...) is text, and several data columns are also text
(`conditions`, `icon`, `stations`), so type-based header detection is
unreliable here. Forcing "has headings" removes that ambiguity for both
tables a classifier applies to every file the crawler touches, not to a
single data source, so this one setting covers both prefixes.

---

## 6. Crawler configuration

**Name:** `weather-crawler-areej`

| Setting | Value | Reason |
|---|---|---|
| Data sources | `raw/weather/`, `raw/weather-clean/` | Two S3 paths in one crawler → one run produces both tables, for direct comparison |
| Classifiers | `weather-clean-csv-areej` | Forces reliable header detection on both sources |
| IAM role | `AWSGlueCrawlerRole-WeatherDataset-areej` | Scoped role |
| Target database | `weather_db_areej` | |
| Table name prefix | `wx_` | Produces `wx_weather` and `wx_weather_clean` |
| Schema updates | Update the table definition in the data catalog | Auto-adapts if the CSV header changes slightly on a future crawl |
| Deleted objects | Ignore the change, don't delete from catalog | Safer default, an accidental S3 deletion shouldn't silently drop a catalog table |
| Schedule | On demand | No recurring cost for a static, one-time dataset |

![Crawler created — weather-crawler-areej, READY, database weather_db_areej, table prefix wx_](ss/Screenshot%202026-07-31%20201526.png)

---

## 7. Crawler run

![Crawler run completed in 37s, 0.105 DPU-hours, 2 table changes](ss/Screenshot%202026-07-31%20201806.png)

Completed in 37 seconds, 0.105 DPU-hours, **"2 table changes, 0 partition
changes."** One run, two tables, confirming the multi-source setup worked as
intended.

---

## 8. Verifying the catalog (assignment requirement #3)

![Glue Tables list — wx_weather and wx_weather_clean in weather_db_areej, both classified as csv](ss/Screenshot%202026-07-31%20201948.png)

Both tables appear in `weather_db_areej`, classification `csv`, pointing at
their respective S3 locations. This screenshot alone satisfies the literal
assignment requirement. Everything below is deeper verification.

### Schema: types were actually inferred, not left as text

![wx_weather schema — 33 columns, real types: string, double, bigint](ss/Screenshot%202026-07-31%20202501.png)

`name`/`datetime` → `string`, `tempmax`/`tempmin`/`temp`/`humidity`/etc. →
`double`, `precipprob` → `bigint`. This is true for **both** tables, the
crawler infers column types from sampled values independently of which SerDe
it ultimately assigns for reading the file.

### Where the two tables actually differ: the SerDe

| | `wx_weather` (original, quoted) | `wx_weather_clean` (unquoted) |
|---|---|---|
| SerDe | `OpenCSVSerde` | `LazySimpleSerDe` |
| Serde parameters | `quoteChar = "`, `separatorChar = ,` | `field.delim = ,` |
| recordCount (catalog estimate) | 3260 | 3251 |

![wx_weather advanced properties — OpenCSVSerde with quoteChar and separatorChar](ss/Screenshot%202026-07-31%20202331.png)

![wx_weather_clean advanced properties — LazySimpleSerDe with field.delim](ss/Screenshot%202026-07-31%20202249.png)

Glue chose `OpenCSVSerde` for the original file specifically because it
detected quoted fields, that SerDe correctly respects the `"..."` quoting
and reads `stations`/`conditions` as single values, not split into extra
columns. This is confirmed indirectly: if quoting had been mishandled, rows
would show misaligned or garbled values, or an inconsistent column count,
neither happened. `LazySimpleSerDe` was chosen for the clean file because,
once the in-field commas were removed, there was nothing left to quote.

---
## 9. Verifying with Athena (proves the catalog is queryable, not just populated)

Query result location set to `s3://week4-task1-areej/athena-results/`.

### `wx_weather_clean`

```sql
SELECT name, datetime, tempmax, tempmin, humidity, conditions, stations
FROM weather_db_areej.wx_weather_clean LIMIT 10;
```

![Athena query result on wx_weather_clean — 10 rows, conditions column shows semicolon-joined values from the cleaning transform](ss/Screenshot%202026-07-31%20203725.png)

Note `conditions` showing `Rain; Partially cloudy`, visible proof the
cleaning script's transform (comma → `; `) is what's stored in this table.

```sql
SELECT COUNT(*) AS row_count FROM weather_db_areej.wx_weather_clean;
```

![COUNT(*) = 3292](ss/Screenshot%202026-07-31%20203805.png)

3,292, matches the true row count of the source file exactly (independently
verified locally before upload), confirming the catalog's own `recordCount`
estimate (3251) undercounts.

```sql
SELECT ROUND(AVG(tempmax), 1) AS avg_high, ROUND(AVG(tempmin), 1) AS avg_low
FROM weather_db_areej.wx_weather_clean;
```

![avg_high = 18.7, avg_low = 7.8](ss/Screenshot%202026-07-31%20203851.png)

### `wx_weather` hit a real data-quality error, then fixed it



```sql
SELECT * FROM weather_db_areej.wx_weather LIMIT 10;
```

![wx_weather SELECT * succeeds post-fix — 10 clean rows returned](ss/Screenshot%202026-07-31%20204303.png)

```sql
SELECT ROUND(AVG(tempmax), 1) AS avg_high FROM weather_db_areej.wx_weather;
```

![avg_high = 18.7 — matches wx_weather_clean exactly](ss/Screenshot%202026-07-31%20204546.png)

`avg_high = 18.7`, identical to `wx_weather_clean`'s result confirming
the two tables represent the same underlying data and that neither the
comma-cleaning transform nor the `NULL`-coercion fix altered any actual
values.

![wx_weather advanced properties post-fix — use.null.for.invalid.data = true persisted as a table property](ss/Screenshot%202026-07-31%20204916.png)


