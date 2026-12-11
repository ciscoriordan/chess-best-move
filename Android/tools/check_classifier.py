#!/usr/bin/env python3
"""Compare Android model output with the shipping iOS model on real crop geometry."""

import argparse
import json
from pathlib import Path
import subprocess
import tempfile

import numpy as np
import onnxruntime
from PIL import Image

from export_classifier import CORE_ML, ROOT


def crops(image, rect):
    x, y, width, height = rect
    result = []
    for row in range(8):
        for column in range(8):
            box = (x + width * column / 8, y + height * row / 8,
                   x + width * (column + 1) / 8, y + height * (row + 1) / 8)
            square = image.crop(box).resize((64, 64), Image.Resampling.BILINEAR)
            result.append(np.asarray(square, dtype=np.float32).transpose(2, 0, 1) / 255)
    return np.stack(result)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path)
    args = parser.parse_args()
    directory = ROOT / "TestData/synthetic"
    labels = json.loads((directory / "labels.json").read_text())["images"]
    selected = [labels[index] for index in [0, 9, 27, 64, 106, 152, 197, 231]]
    description = [crops(Image.open(directory / row["file"]).convert("RGB"), row["board_rect"]) for row in selected]
    options = onnxruntime.SessionOptions()
    options.intra_op_num_threads = 2
    session = onnxruntime.InferenceSession(str(args.model), sess_options=options, providers=["CPUExecutionProvider"])

    with tempfile.TemporaryDirectory() as temporary:
        source = Path(temporary) / "squares.bin"
        output = Path(temporary) / "reference.bin"
        np.stack(description).tofile(source)
        subprocess.run(["xcrun", "swift", str(Path(__file__).with_name("coreml_reference.swift")),
                        str(CORE_ML), str(source), str(output)], check=True)
        reference = np.fromfile(output, dtype=np.float32).reshape((len(selected), 64 * 14))

    converted = np.stack([
        np.concatenate([value.reshape(-1) for value in session.run(["logits", "highlight"], {"squares": batch})])
        for batch in description
    ])
    deviation = float(np.max(np.abs(reference - converted)))
    split = 64 * 13
    original_classes = np.argmax(reference[:, :split].reshape((-1, 13)), axis=1)
    android_classes = np.argmax(converted[:, :split].reshape((-1, 13)), axis=1)
    assert np.array_equal(original_classes, android_classes), "Piece predictions changed"
    assert np.array_equal(reference[:, split:] >= 0, converted[:, split:] >= 0), "Highlight decisions changed"
    assert deviation < 0.06, deviation
    print(f"{original_classes.size} piece and highlight decisions agree. Maximum logit error {deviation:.5f}.")


if __name__ == "__main__":
    main()
