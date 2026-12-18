"""Fetch the SC117 IQ3_XXS model into Strata's Docker data volume."""

import fcntl
from pathlib import Path
import sys

sys.path.insert(0, "/opt/strata/terminal")
import setup


MODELS = Path("/data/Strata-data/models")
QUANT = "IQ3_XXS"
NAME = "Qwen3.8-Flash-Next-GSQ-RCO"
REVISION = "04a2337d39ffd8cc9e2f1e9e4d89ee63cc33443e"
SOURCE = f"https://huggingface.co/SC117/{NAME}-abliterated-GGUF/resolve/{REVISION}/{QUANT}"
SHARDS = (
    (47342144896, "03b11926b41a3d7f7a008882b1bc7a6330a3c9c43d3cad4598d31dc73042fdc5"),
    (28800138432, "316b46f3a2dbd68c900f43136ab9449f9dcc3725dfd8c794847c204bc161e113"),
)


def main():
    destination = MODELS / "sc117-iq3-xxs"
    destination.mkdir(parents=True, exist_ok=True)
    with (destination / ".download-lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        for index, expected in enumerate(SHARDS, start=1):
            suffix = f"{QUANT}-{index:05d}-of-00002.gguf"
            shard = destination / f"{NAME}-abliterated-{suffix}"
            stock = MODELS / QUANT / f"{NAME}-{suffix}"
            # The n-gram shard is identical. Check the bytes before sharing it.
            if index == 2 and not shard.exists() and stock.is_file() and stock.stat().st_size == expected[0]:
                print(f"Checking the installed {QUANT} n-gram shard for reuse.", flush=True)
                if setup._hash_file(stock, expected[0]) == expected[1]:
                    shard.hardlink_to(stock)
                    print("Reused the installed n-gram shard.", flush=True)
                    continue
            if index == 2 and shard.is_file() and stock.is_file() and shard.samefile(stock):
                continue
            setup.download(f"{SOURCE}/{shard.name}", shard, expect=expected)


if __name__ == "__main__":
    main()
