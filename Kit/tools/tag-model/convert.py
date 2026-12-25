"""Turns the picture half of SigLIP 2 into Core ML with 8 bits for each weight:
convert.py siglip2_b16_256.npz out.mlpackage

It reads Google's own file. The text half stays out: `tags.py` needs it, the
app doesn't.
"""

import sys

import coremltools as ct
import coremltools.optimize.coreml as cto
import numpy as np
from coremltools.converters.mil import Builder as mb

SIDE, PATCH, WIDTH, HEADS, LAYERS = 256, 16, 768, 12, 12


def convert(source):
    file = np.load(source)

    def get(name):
        return file["params/img/" + name].astype(np.float32)

    def norm(x, path, layer=...):
        return mb.layer_norm(x=x, axes=[-1], gamma=get(path + "/scale")[layer], beta=get(path + "/bias")[layer], epsilon=np.float32(1e-6))

    def linear(x, path, inputs, layer=...):
        weight, bias = get(path + "/kernel")[layer], get(path + "/bias")[layer]
        return mb.linear(x=x, weight=weight.reshape(inputs, -1).T, bias=bias.reshape(-1))

    def attention(x, onto, path, layer=...):
        def heads(value, name):
            value = linear(value, f"{path}/{name}", WIDTH, layer)
            return mb.transpose(x=mb.reshape(x=value, shape=[1, -1, HEADS, WIDTH // HEADS]), perm=[0, 2, 1, 3])

        y = mb.scaled_dot_product_attention(query=heads(x, "query"), key=heads(onto, "key"), value=heads(onto, "value"))
        return linear(mb.reshape(x=mb.transpose(x=y, perm=[0, 2, 1, 3]), shape=[1, -1, WIDTH]), path + "/out", WIDTH, layer)

    def perceptron(x, path, layer=...):
        # GELU with a sigmoid: 1 + tanh(z) = 2 * sigmoid(2z). The one that Core ML
        # has loses its small negative numbers with 16 bits.
        y = linear(x, path + "/Dense_0", WIDTH, layer)
        slope = mb.mul(x=np.float32(2 * 0.7978845608 * 0.044715), y=mb.mul(x=y, y=y))
        z = mb.mul(x=y, y=mb.add(x=np.float32(2 * 0.7978845608), y=slope))
        y = mb.mul(x=y, y=mb.sigmoid(x=z))
        return linear(y, path + "/Dense_1", WIDTH * 4, layer)

    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 3, SIDE, SIDE))], opset_version=ct.target.macOS15)
    def program(picture):
        x = mb.conv(
            x=picture, weight=get("embedding/kernel").transpose(3, 2, 0, 1), bias=get("embedding/bias"),
            strides=[PATCH, PATCH], pad_type="valid")
        x = mb.transpose(x=mb.reshape(x=x, shape=[1, WIDTH, -1]), perm=[0, 2, 1])
        x = mb.add(x=x, y=mb.const(val=get("pos_embedding"), name="places"))
        block = "Transformer/encoderblock/"
        for layer in range(LAYERS):
            y = norm(x, block + "LayerNorm_0", layer)
            x = mb.add(x=x, y=attention(y, y, block + "MultiHeadDotProductAttention_0", layer))
            x = mb.add(x=x, y=perceptron(norm(x, block + "LayerNorm_1", layer), block + "MlpBlock_0", layer))
        x = norm(x, "Transformer/encoder_norm")
        x = attention(get("MAPHead_0/probe"), x, "MAPHead_0/MultiHeadDotProductAttention_0")
        x = mb.add(x=x, y=perceptron(norm(x, "MAPHead_0/LayerNorm_0"), "MAPHead_0/MlpBlock_0"))
        return mb.reshape(x=x, shape=[1, WIDTH], name="numbers")

    model = ct.convert(program, minimum_deployment_target=ct.target.macOS15, compute_precision=ct.precision.FLOAT16)
    eight = cto.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8", granularity="per_channel")
    # What says where on the picture a piece is has no channels: 8 bits are too few.
    return cto.linear_quantize_weights(model, cto.OptimizationConfig(global_config=eight, op_name_configs={"places_to_fp16": None}))


if __name__ == "__main__":
    convert(sys.argv[1]).save(sys.argv[2])
