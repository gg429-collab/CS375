#!/bin/bash
set -e
mkdir -p sql notebooks local-store rustfs-data rustfs-logs
sudo chown -R 10001 rustfs-data
cat > docker-compose.yml << 'EOF'
services:
  rustfs:
    image: rustfs/rustfs:latest
    ports:
      - "9000:9000"
      - "9001:9001"
    volumes:
      - ./rustfs-data:/data
      - ./rustfs-logs:/logs
  lab:
    image: python:3.12-slim
    working_dir: /workspace
    depends_on: [rustfs]
    volumes:
      - ./:/workspace
      - ./local-store:/data/local
    environment:
      AWS_ACCESS_KEY_ID: rustfsadmin
      AWS_SECRET_ACCESS_KEY: rustfsadmin
      S3_ENDPOINT: "http://rustfs:9000"
      HF_TOKEN: ${HF_TOKEN:-}
    command: sleep infinity
EOF
cat > .env << 'EOF'
HF_TOKEN=
EOF
cat > sql/00_attach.sql << 'EOF'
INSTALL ducklake; LOAD ducklake;
INSTALL httpfs;   LOAD httpfs;
CREATE OR REPLACE SECRET rustfs (
    TYPE s3, KEY_ID 'rustfsadmin', SECRET 'rustfsadmin',
    ENDPOINT 'rustfs:9000', URL_STYLE 'path', USE_SSL false
);
ATTACH 'ducklake:metadata.ducklake' AS lake (DATA_PATH 's3://lakehouse/');
USE lake;
CREATE SCHEMA IF NOT EXISTS raw;
CREATE SCHEMA IF NOT EXISTS silver;
CREATE SCHEMA IF NOT EXISTS gold;
EOF
cat > notebooks/01_ingest_raw.py << 'EOF'
import duckdb, boto3
from datasets import load_dataset
con = duckdb.connect()
con.execute(open("sql/00_attach.sql").read())
s3 = boto3.client("s3", endpoint_url="http://rustfs:9000",
    aws_access_key_id="rustfsadmin", aws_secret_access_key="rustfsadmin")
try:
    s3.create_bucket(Bucket="lakehouse")
except Exception as e:
    print("bucket exists or error (ok):", e)
print("Loading small COCO sample...")
coco = load_dataset("HuggingFaceM4/COCO", split="validation[:20]")
rows = []
for i, ex in enumerate(coco):
    img = ex["image"]
    key = f"assets/coco/images/img_{i}.jpg"
    buf_path = f"/tmp/img_{i}.jpg"
    img.save(buf_path)
    s3.upload_file(buf_path, "lakehouse", key)
    uri = f"s3://lakehouse/{key}"
    caption = ex.get("sentences", {}).get("raw", "") if isinstance(ex.get("sentences"), dict) else ""
    rows.append({"image_uri": uri, "caption": str(caption), "split": "val"})
import pandas as pd
df = pd.DataFrame(rows)
con.register("coco_df", df)
con.execute("CREATE OR REPLACE TABLE raw.coco_annotations AS SELECT * FROM coco_df;")
print("Snapshot check:")
print(con.sql("FROM ducklake_snapshots('lake')"))
print("Raw COCO table:")
print(con.sql("SELECT * FROM raw.coco_annotations LIMIT 5"))
EOF
cat > notebooks/02_silver_gold.py << 'EOF'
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
EOF
cat > notebooks/03_push_to_hub.py << 'EOF'
import duckdb
from datasets import Dataset
con = duckdb.connect()
con.execute(open("sql/00_attach.sql").read())
df = con.sql("SELECT * FROM gold.coco_training").df()
ds = Dataset.from_pandas(df)
ds.push_to_hub("your-username/lakehouse-coco-gold")
print("Pushed to hub.")
EOF
echo "DONE."
