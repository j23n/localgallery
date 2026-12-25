"""SigLIP 2 in NumPy, from Google's own files. Slow, but it needs nothing else."""

import numpy as np

HEADS = 12
# What Google's model multiplies a likeness by, and adds to it.
SCALE, BIAS = 112.9, -16.77


def _gelu(x):
    return 0.5 * x * (1 + np.tanh(0.7978845608 * (x + 0.044715 * x * x * x)))


class SigLIP:
    def __init__(self, weights, tokenizer=None):
        self.file = np.load(weights)
        self.tokenizer = tokenizer
        self.halves = {}

    def _half(self, name, bits8=False):
        """The weights of one half. With 8 bits, they're rounded as Core ML does it."""
        if name not in self.halves:
            start = f"params/{name}/"
            half = {key[len(start):]: self.file[key].astype(np.float32) for key in self.file.files if key.startswith(start)}
            self.halves[name] = {key: self._rounded(key, value) for key, value in half.items()} if bits8 else half
        return self.halves[name]

    @staticmethod
    def _rounded(key, value):
        if not key.endswith("kernel"):
            return value
        layered = "encoderblock" in key
        # One scale for each number that comes out.
        axes = tuple(range(1 if layered else 0, value.ndim - 1))
        if any(part in key for part in ("query", "key/", "value")):
            axes = (1,) if layered else (0,)
        scale = np.abs(value).max(axis=axes, keepdims=True) / 127
        return np.round(value / np.maximum(scale, 1e-12)) * scale

    @staticmethod
    def _norm(x, part, path, layer=...):
        x = x - x.mean(-1, keepdims=True)
        x /= np.sqrt((x * x).mean(-1, keepdims=True) + 1e-6)
        return x * part[path + "/scale"][layer] + part[path + "/bias"][layer]

    @staticmethod
    def _attention(x, onto, part, path, layer=...):
        def heads(value, name):
            kernel = part[f"{path}/{name}/kernel"][layer]
            y = value @ kernel.reshape(kernel.shape[0], -1) + part[f"{path}/{name}/bias"][layer].reshape(-1)
            # In one piece, or NumPy multiplies them slowly.
            return np.ascontiguousarray(y.reshape(*y.shape[:2], HEADS, -1).transpose(0, 2, 1, 3))

        q, k, v = heads(x, "query"), heads(onto, "key"), heads(onto, "value")
        weights = q @ k.transpose(0, 1, 3, 2) / q.shape[-1] ** 0.5
        weights = np.exp(weights - weights.max(-1, keepdims=True))
        y = ((weights / weights.sum(-1, keepdims=True)) @ v).transpose(0, 2, 1, 3)
        kernel = part[path + "/out/kernel"][layer]
        return y.reshape(*y.shape[:2], -1) @ kernel.reshape(-1, kernel.shape[-1]) + part[path + "/out/bias"][layer]

    @staticmethod
    def _perceptron(x, part, path, layer=...):
        x = _gelu(x @ part[path + "/Dense_0/kernel"][layer] + part[path + "/Dense_0/bias"][layer])
        return x @ part[path + "/Dense_1/kernel"][layer] + part[path + "/Dense_1/bias"][layer]

    def _encoder(self, x, part, path):
        block = path + "/encoderblock/"
        for layer in range(part[block + "LayerNorm_0/scale"].shape[0]):
            y = self._norm(x, part, block + "LayerNorm_0", layer)
            x = x + self._attention(y, y, part, block + "MultiHeadDotProductAttention_0", layer)
            x = x + self._perceptron(self._norm(x, part, block + "LayerNorm_1", layer), part, block + "MlpBlock_0", layer)
        return self._norm(x, part, path + "/encoder_norm")

    @staticmethod
    def _unit(x):
        return x / np.linalg.norm(x, axis=-1, keepdims=True)

    def words(self, phrases):
        """What each phrase means, as 768 numbers of length 1."""
        import sentencepiece

        reader = sentencepiece.SentencePieceProcessor(model_file=self.tokenizer)
        part, result = self._half("txt"), []
        ids = np.zeros((len(phrases), 64), int)
        for row, phrase in zip(ids, phrases):
            pieces = reader.encode(phrase.lower())[:63] + [1]
            row[: len(pieces)] = pieces
        for start in range(0, len(ids), 32):
            x = part["Embed_0/embedding"][ids[start : start + 32]] + part["pos_embedding"]
            x = self._encoder(x, part, "Encoder_0")[:, -1]
            result.append(x @ part["head/kernel"] + part["head/bias"])
        return self._unit(np.concatenate(result))

    def picture(self, image):
        """What's on a picture, as 768 numbers of length 1, as the app's model with 8 bits sees it."""
        from PIL import Image, ImageOps

        part = self._half("img", bits8=True)
        image = ImageOps.exif_transpose(image).convert("RGB").resize((256, 256), Image.BILINEAR)
        x = np.asarray(image, np.float32) / 127.5 - 1
        pieces = x.reshape(16, 16, 16, 16, 3).transpose(0, 2, 1, 3, 4).reshape(1, 256, -1)
        x = pieces @ part["embedding/kernel"].reshape(-1, 768) + part["embedding/bias"] + part["pos_embedding"]
        x = self._encoder(x, part, "Transformer")
        x = self._attention(part["MAPHead_0/probe"], x, part, "MAPHead_0/MultiHeadDotProductAttention_0")
        x = x + self._perceptron(self._norm(x, part, "MAPHead_0/LayerNorm_0"), part, "MAPHead_0/MlpBlock_0")
        return self._unit(x[0, 0])
