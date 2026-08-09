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

print("Loading small COCO sample (streaming, parquet-based repo)...")
coco = load_dataset("detection-datasets/coco", split="val", streaming=True)

rows = []
for i, ex in enumerate(coco):
    if i >= 20:
        break
    img = ex["image"]
    key = f"assets/coco/images/img_{i}.jpg"
    buf_path = f"/tmp/img_{i}.jpg"
    img.save(buf_path)
    s3.upload_file(buf_path, "lakehouse", key)
    uri = f"s3://lakehouse/{key}"
    objects = ex.get("objects", {})
    categories = objects.get("category", []) if isinstance(objects, dict) else []
    rows.append({"image_uri": uri, "caption": str(categories), "split": "val"})
    print(f"ingested image {i}")

import pandas as pd
df = pd.DataFrame(rows)
con.register("coco_df", df)
con.execute("CREATE OR REPLACE TABLE raw.coco_annotations AS SELECT * FROM coco_df;")

print("Snapshot check:")
print(con.sql("FROM ducklake_snapshots('lake')"))
print("Raw COCO table:")
print(con.sql("SELECT * FROM raw.coco_annotations LIMIT 5"))
