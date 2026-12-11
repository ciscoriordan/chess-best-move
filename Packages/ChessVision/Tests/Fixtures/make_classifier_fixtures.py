#!/usr/bin/env python3
"""Builds the tiny Core ML classifier fixtures used by DetectorClassifierTests.swift.

The fixtures have the input and output layouts of the retrained piece classifier (a fixed batch of
64 squares, input [64, 3, 64, 64]) with trivial weights: each crop's mean color goes through a
fixed linear layer. They test how CoreMLSquareClassifier batches, pads and reads outputs, not
recognition.

  fixed64_4d.mlpackage  logits [1, 1, 64, 13], highlight [1, 1, 64, 1], metadata
                        calibration_temperature = 0.5
  fixed64_2d.mlpackage  logits [64, 13], highlight [64, 1], no calibration metadata

Run from the repository root:
  training/.venv/bin/python Packages/ChessVision/Tests/Fixtures/make_classifier_fixtures.py
"""
from pathlib import Path

import coremltools as ct
import numpy as np
from coremltools.converters.mil import Builder as mb
from coremltools.converters.mil.mil import types

OUT = Path(__file__).resolve().parent
WEIGHTS = (np.random.RandomState(0).randn(13, 3) * 10).astype(np.float32)
BIAS = (np.arange(13) * 0.01).astype(np.float32)


def build(name, logits_shape, highlight_shape, temperature=None):
    @mb.program(input_specs=[mb.TensorSpec(shape=(64, 3, 64, 64), dtype=types.float)])
    def program(squares):
        mean = mb.reduce_mean(x=squares, axes=[2, 3], keep_dims=False)
        linear = mb.linear(x=mean, weight=WEIGHTS, bias=BIAS)
        logits = mb.reshape(x=linear, shape=logits_shape, name="logits")
        brightness = mb.reduce_mean(x=mean, axes=[1], keep_dims=True)
        highlight = mb.reshape(x=brightness, shape=highlight_shape, name="highlight")
        return logits, highlight

    model = ct.convert(program, convert_to="mlprogram", minimum_deployment_target=ct.target.iOS17)
    model.author = "ChessVision test fixture"
    if temperature is not None:
        model.user_defined_metadata["calibration_temperature"] = str(temperature)
    model.save(str(OUT / f"{name}.mlpackage"))


build("fixed64_4d", (1, 1, 64, 13), (1, 1, 64, 1), temperature=0.5)
build("fixed64_2d", (64, 13), (64, 1))
print("wrote", OUT)
