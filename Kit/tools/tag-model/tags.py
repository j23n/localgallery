"""Works out what each tag in tags.txt means to SigLIP 2, for the app:
tags.py siglip2_b16_256.npz gemma_tokenizer.model

It writes `words.bin`: for each tag with words, in the list's order, 768 signed
bytes. `learn.py` has to follow when the list has other tags than before.
"""

import sys
from pathlib import Path

import numpy as np

from siglip import SigLIP

FOLDER = Path(__file__).parent / "../../Sources/GalleryTags/Tags"


def tags():
    """Each tag's path and words."""
    result, group = [], ""
    for line in (FOLDER / "tags.txt").read_text().splitlines():
        parts = [part.strip() for part in line.split("|")]
        if not parts[0] or line.startswith("#"):
            continue
        if len(parts) == 1:
            group = parts[0]
        else:
            result.append((f"{group}/{parts[0]}", parts[1]))
    return result


def rounded(numbers):
    """The app keeps each number in a byte."""
    return np.round(numbers / np.abs(numbers).max(-1, keepdims=True) * 127).astype(np.int8)


def unit(numbers):
    numbers = numbers.astype(np.float32)
    return numbers / np.linalg.norm(numbers, axis=-1, keepdims=True)


if __name__ == "__main__":
    model = SigLIP(sys.argv[1], sys.argv[2])
    words = [words for _, words in tags() if words]
    rounded(model.words([f"This is a photo of {one}." for one in words])).tofile(FOLDER / "words.bin")
    print(len(words), "tags")
