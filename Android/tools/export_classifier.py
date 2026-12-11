#!/usr/bin/env python3
"""Convert the pinned shipping Core ML graph and weight blobs to ONNX for Android."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
import struct

import numpy as np
import onnx
from onnx import TensorProto, helper, numpy_helper


ROOT = Path(__file__).resolve().parents[2]
CORE_ML = ROOT / "Packages/ChessVision/Sources/ChessVision/Model/PieceClassifier.mlmodelc"
METADATA = ROOT / "Packages/ChessVision/ModelSource/PieceClassifier.json"
STATEMENT = re.compile(
    r"^\s+tensor<(\w+), \[([\d, ]*)\]> (\w+) = (\w+)\((.*?)\)\[.*\];$"
)


def constant(line, kind, shape, weights):
    if kind == "string":
        return re.search(r'val = tensor<string, \[\]>\("([^"]+)"\)', line)[1]
    dtype = {"fp16": "<f2", "int32": "<i4", "bool": "?"}[kind]
    blob = re.search(r"offset = tensor<uint64, \[\]>\((\d+)\)", line)
    if blob:
        offset = int(blob[1])
        marker, stored_type, length, data_offset = struct.unpack_from("<IIQQ", weights, offset)
        assert marker == 0xDEADBEEF and stored_type == 1 and kind == "fp16"
        assert length == int(np.prod(shape)) * np.dtype(dtype).itemsize
        return np.frombuffer(weights, dtype, count=int(np.prod(shape)), offset=data_offset).astype(np.float32).reshape(shape)

    literal = re.search(r"val = tensor<[^>]*>\((.*?)\)\];$", line)[1]
    if kind == "fp16":
        numbers = [float.fromhex(value) if "0x" in value else float(value)
                   for value in re.findall(r"[-+]?0x[\da-f]+(?:\.[\da-f]*)?p[-+]?\d+|[-+]?\d+(?:\.\d+)?", literal)]
        return np.array(numbers, dtype=np.float16).astype(np.float32).reshape(shape)
    if kind == "int32":
        return np.array(re.findall(r"-?\d+", literal), dtype=np.int32).reshape(shape)
    return np.array([item == "true" for item in re.findall(r"true|false", literal)], dtype=bool).reshape(shape)


def convert():
    program = (CORE_ML / "model.mil").read_bytes()
    weights = (CORE_ML / "weights/weight.bin").read_bytes()
    metadata = json.loads(METADATA.read_text())
    combined_hash = sha256(b"model.mil:" + program + b"weights/weight.bin:" + weights).hexdigest()
    if combined_hash != metadata["weights_sha256"]:
        raise ValueError("Core ML graph and weights differ from the release record")

    constants = {}
    nodes = []
    used = set()
    binary = {"add": "Add", "sub": "Sub", "mul": "Mul"}
    for line in program.decode().splitlines():
        match = STATEMENT.match(line)
        if not match:
            if " = " in line and line.strip().startswith("tensor<"):
                raise ValueError(f"Unsupported MIL statement: {line}")
            continue
        kind, dimensions, name, op, inputs = match.groups()
        shape = tuple(int(dimension) for dimension in dimensions.split(",") if dimension.strip())
        if op == "const":
            constants[name] = constant(line, kind, shape, weights)
            continue
        args = dict(re.findall(r"(\w+) = (\w+)", inputs))
        attrs = {}
        if op in binary:
            onnx_op, arguments = binary[op], [args["x"], args["y"]]
        elif op == "cast":
            assert constants[args["dtype"]] in {"fp32", "fp16"}
            # Use exact half-precision weights and float32 intermediates on CPU.
            onnx_op, arguments = "Identity", [args["x"]]
        elif op == "relu":
            onnx_op, arguments = "Relu", [args["x"]]
        elif op == "conv":
            pad_type = constants[args["pad_type"]]
            assert pad_type in {"custom", "valid"}
            padding = constants[args["pad"]].tolist()
            if pad_type == "valid":
                assert padding == [0, 0, 0, 0]
            onnx_op, arguments = "Conv", [args[key] for key in ("x", "weight", "bias")]
            attrs = dict(pads=[padding[0], padding[2], padding[1], padding[3]],
                         strides=constants[args["strides"]].tolist(),
                         dilations=constants[args["dilations"]].tolist(),
                         group=int(constants[args["groups"]]))
        elif op == "reduce_mean":
            onnx_op, arguments = "ReduceMean", [args["x"]]
            attrs = dict(axes=constants[args["axes"]].tolist(), keepdims=int(constants[args["keep_dims"]]))
        elif op == "linear":
            onnx_op, arguments = "Gemm", [args[key] for key in ("x", "weight", "bias")]
            attrs = {"transB": 1}
        else:
            raise ValueError(f"Unsupported MIL operation: {op}")
        used.update(arguments)
        nodes.append(helper.make_node(onnx_op, arguments, [name], **attrs))

    specs = metadata["coreml"]["io"]
    value_info = lambda spec: helper.make_tensor_value_info(spec["name"], TensorProto.FLOAT, spec["shape"])
    graph = helper.make_graph(nodes, "PieceClassifier", list(map(value_info, specs["inputs"])),
                              list(map(value_info, specs["outputs"])),
                              [numpy_helper.from_array(value, name) for name, value in constants.items() if name in used])
    model = helper.make_model(graph, producer_name="Chess Best Next Move", ir_version=9,
                              opset_imports=[helper.make_opsetid("", 17)])
    helper.set_model_props(model, {"coreml_weights_sha256": combined_hash, "version": metadata["version"]})
    onnx.checker.check_model(model, full_check=True)
    return model


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    model = convert()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    temporary = args.output.with_suffix(".onnx.tmp")
    onnx.save(model, temporary)
    temporary.replace(args.output)
    print(f"{args.output}: {len(model.graph.node)} nodes, {sha256(args.output.read_bytes()).hexdigest()}")
