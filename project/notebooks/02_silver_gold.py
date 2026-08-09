import duckdb

con = duckdb.connect()
con.execute(open("sql/00_attach.sql").read())

con.execute("""
CREATE OR REPLACE TABLE silver.coco_annotations AS
SELECT DISTINCT image_uri, caption, split FROM raw.coco_annotations WHERE image_uri IS NOT NULL;
""")

con.execute("ALTER TABLE silver.coco_annotations ADD COLUMN ingested_at TIMESTAMP;")
con.execute("UPDATE silver.coco_annotations SET ingested_at = now();")

con.execute("""
CREATE OR REPLACE TABLE gold.coco_training AS
SELECT image_uri, caption, split FROM silver.coco_annotations;
""")

print("All snapshots:")
print(con.sql("FROM ducklake_snapshots('lake')"))

# find the snapshot where silver.coco_annotations was first created+populated
snaps = con.sql("FROM ducklake_snapshots('lake')").df()
target_version = None
for _, row in snaps.iterrows():
    changes = str(row["changes"])
    if "silver.coco_annotations" in changes and "tables_created" in changes:
        target_version = row["snapshot_id"]

print(f"Using version {target_version} for time travel demo")
print("Time travel:")
print(con.sql(f"SELECT * FROM silver.coco_annotations AT (VERSION => {target_version}) LIMIT 5;"))

con.execute("DELETE FROM silver.coco_annotations WHERE split = 'val';")
print("After bad delete:", con.sql("SELECT COUNT(*) FROM silver.coco_annotations").fetchone())

con.execute(f"""
CREATE OR REPLACE TABLE silver.coco_annotations AS
SELECT * FROM silver.coco_annotations AT (VERSION => {target_version});
""")
print("After rollback:", con.sql("SELECT COUNT(*) FROM silver.coco_annotations").fetchone())
