import duckdb
con = duckdb.connect()
con.execute(open("sql/00_attach.sql").read())
con.execute("""
CREATE OR REPLACE TABLE silver.coco_annotations AS
SELECT DISTINCT image_uri, caption, split FROM raw.coco_annotations WHERE image_uri IS NOT NULL;
""")
con.execute("ALTER TABLE silver.coco_annotations ADD COLUMN ingested_at TIMESTAMP DEFAULT now();")
con.execute("""
CREATE OR REPLACE TABLE gold.coco_training AS
SELECT image_uri, caption, split FROM silver.coco_annotations;
""")
print("All snapshots:")
print(con.sql("FROM ducklake_snapshots('lake')"))
print("Time travel to version 1:")
print(con.sql("SELECT * FROM silver.coco_annotations AT (VERSION => 1) LIMIT 5;"))
con.execute("DELETE FROM silver.coco_annotations WHERE split = 'val';")
print("After bad delete:", con.sql("SELECT COUNT(*) FROM silver.coco_annotations").fetchone())
con.execute("""
CREATE OR REPLACE TABLE silver.coco_annotations AS
SELECT * FROM silver.coco_annotations AT (VERSION => 1);
""")
print("After rollback:", con.sql("SELECT COUNT(*) FROM silver.coco_annotations").fetchone())
