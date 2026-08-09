import duckdb
from datasets import Dataset

con = duckdb.connect()
con.execute(open("sql/00_attach.sql").read())

df = con.sql("SELECT * FROM gold.coco_training").df()
ds = Dataset.from_pandas(df)
ds.push_to_hub("Gabe-collab/lakehouse-coco-gold")
print("Pushed to hub.")
