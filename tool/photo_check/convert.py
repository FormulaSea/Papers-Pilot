#!/usr/bin/env python3
"""Writes assets/photo_check/ from the website's photo check model, for lib/core/photo_check.dart.

Model: NSFWJS 4.3.0, MobileNetV2, 224 px, 8-bit weights (MIT, Infinite Red). Get it as the website's
scripts/photo_check/README.md says (it ends with model.json and model-1.bin), then:

  python3 tool/photo_check/convert.py <folder with model.json and model-1.bin>

The weights are copied as they are; net.json is the list of layers and where each weight lies.
"""
import json
import math
import shutil
import sys
from pathlib import Path

src = Path(sys.argv[1])
out = Path(__file__).resolve().parents[2] / "assets" / "photo_check"
model = json.loads((src / "model.json").read_text())

weights, at = {}, 0
for w in model["weightsManifest"][0]["weights"]:
    q, n = w["quantization"], math.prod(w["shape"])
    assert q["dtype"] == "uint8"
    weights[w["name"]] = [at, w["shape"], q["min"], q["scale"]]
    at += n
assert at == (src / "model-1.bin").stat().st_size

kinds = {"Conv2D": "conv", "DepthwiseConv2D": "depth", "BatchNormalization": "norm", "ReLU": "relu6", "Add": "add",
         "ZeroPadding2D": "pad", "AveragePooling2D": "mean", "Dense": "dense"}
passes = {"InputLayer", "Flatten", "Dropout"}  # nothing to do when the net only answers
layers, same = [], {}
for x in model["modelTopology"]["model_config"]["config"]["layers"]:
    c, name = x["config"], x["name"]
    ins = [same.get(i[0], i[0]) for n in x["inbound_nodes"] for i in n]
    if x["class_name"] in passes:
        same[name] = ins[0] if ins else ""
        continue
    item = {"n": name, "k": kinds[x["class_name"]], "i": ins}
    if item["k"] in ("conv", "depth"):
        item["s"] = c["strides"][0]
        item["same"] = c["padding"] == "same"
        assert c["activation"] == "linear" and not c["use_bias"] and c["dilation_rate"] == [1, 1]
    if item["k"] == "pad":
        assert c["padding"] == [[0, 1], [0, 1]]
    if item["k"] == "dense":
        item["act"] = c["activation"]
    layers.append(item)

out.mkdir(parents=True, exist_ok=True)
(out / "net.json").write_text(json.dumps({"layers": layers, "weights": weights}, separators=(",", ":")))
shutil.copyfile(src / "model-1.bin", out / "weights.bin")
print(len(layers), "layers,", len(weights), "weights")
