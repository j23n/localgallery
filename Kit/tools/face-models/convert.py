"""Turns a face model from ONNX into Core ML: convert.py model.onnx side out.mlpackage

coremltools dropped its own ONNX reader, so this has the few operations that
the face models are made of.
"""

import sys

import coremltools as ct
import numpy as np
import onnx
from coremltools.converters.mil import Builder as mb
from onnx import numpy_helper


def convert(source, side):
    graph = onnx.load(source).graph
    constants = {item.name: numpy_helper.to_array(item) for item in graph.initializer}
    start = next(item.name for item in graph.input if item.name not in constants)

    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 3, side, side))], opset_version=ct.target.macOS15)
    def program(picture):
        values = {start: picture}

        def get(name):
            if name in values:
                return values[name]
            value = constants[name]
            return value.astype(np.float32) if value.dtype.kind == "f" else value.astype(np.int32)

        for node in graph.node:
            options = {item.name: onnx.helper.get_attribute_value(item) for item in node.attribute}
            kind, inputs = node.op_type, node.input
            top, left, bottom, right = options.get("pads", [0] * 4)
            padding = {"pad_type": "custom", "pad": [top, bottom, left, right]}
            if kind == "Constant":
                constants[node.output[0]] = numpy_helper.to_array(options["value"])
                continue
            x = get(inputs[0])
            if kind == "Conv":
                y = mb.conv(
                    x=x, weight=get(inputs[1]), bias=get(inputs[2]) if len(inputs) > 2 else None,
                    strides=options.get("strides", [1, 1]), dilations=options.get("dilations", [1, 1]),
                    groups=options.get("group", 1), **padding)
            elif kind == "BatchNormalization":
                gamma, beta, mean, variance = (get(name) for name in inputs[1:5])
                flat = len(x.shape) == 2
                y = mb.batch_norm(
                    x=mb.expand_dims(x=x, axes=[2, 3]) if flat else x, gamma=gamma, beta=beta, mean=mean,
                    variance=variance, epsilon=np.float32(options.get("epsilon", 1e-5)))
                y = mb.squeeze(x=y, axes=[2, 3]) if flat else y
            elif kind == "PRelu":
                y = mb.prelu(x=x, alpha=get(inputs[1]).reshape(-1))
            elif kind in ("Add", "Sub", "Mul"):
                y = {"Add": mb.add, "Sub": mb.sub, "Mul": mb.mul}[kind](x=x, y=get(inputs[1]))
            elif kind in ("Dropout", "Identity"):
                y = x
            elif kind == "Flatten":
                y = mb.reshape(x=x, shape=[1, -1])
            elif kind == "Gemm":
                weight = get(inputs[1])
                y = mb.linear(x=x, weight=weight if options.get("transB") else weight.T, bias=get(inputs[2]))
            elif kind == "Relu":
                y = mb.relu(x=x)
            elif kind == "Sigmoid":
                y = mb.sigmoid(x=x)
            elif kind == "MaxPool":
                y = mb.max_pool(x=x, kernel_sizes=options["kernel_shape"], strides=options["strides"], **padding)
            elif kind == "Transpose":
                y = mb.transpose(x=x, perm=options["perm"])
            elif kind == "Reshape":
                y = mb.reshape(x=x, shape=get(inputs[1]))
            elif kind == "Resize":
                y = mb.upsample_nearest_neighbor(x=x, scale_factor_height=2, scale_factor_width=2)
            else:
                raise SystemExit(f"{source} has an operation that isn't here: {kind}")
            values[node.output[0]] = y
        # The names stay, so the app finds each output.
        ends = tuple(mb.identity(x=values[item.name], name=item.name) for item in graph.output)
        return ends if len(ends) > 1 else ends[0]

    return ct.convert(program, minimum_deployment_target=ct.target.macOS15, compute_precision=ct.precision.FLOAT16)


if __name__ == "__main__":
    convert(sys.argv[1], int(sys.argv[2])).save(sys.argv[3])
