"""Learns when a tag is right, for the app:
learn.py siglip2_b16_256.npz folder

SigLIP 2 gives each tag a score, but a good score for one tag is a poor one for
another. So this learns from photos whose tags people confirmed or refused
(Open Images, the ones in photos.txt), and writes `choice.json`. It gets the
photos into the folder, about 1.3 GB, and keeps there what the model says.
"""

import base64
import csv
import json
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np
from PIL import Image

from siglip import BIAS, SCALE, SigLIP
from tags import FOLDER, rounded, tags, unit

LISTS = {
    "names.csv": "https://storage.googleapis.com/openimages/v7/oidv7-class-descriptions.csv",
    "labels.csv": "https://storage.googleapis.com/openimages/v7/oidv7-val-annotations-human-imagelabels.csv",
}
PHOTO = "https://open-images-dataset.s3.amazonaws.com/validation/{}.jpg"

# What Open Images calls a tag, where it isn't the tag's own name.
NAMES = {
    "Airshow": ["air show"], "Amphitheater": ["amphitheatre"], "Autumn Leaves": ["autumn"],
    "Baseball": ["baseball (sport)", "college baseball"], "Basketball": ["basketball (sport)"], "Blackberry": ["blackberry (plant)"],
    "Bridge": ["bridge (structure)"], "Brownie": ["chocolate brownie"], "Buddhist Temple": ["wat (temple)"], "Caprese": ["caprese salad"],
    "Cemetery": ["cemetery", "grave"], "Chrysanthemum": ["chrysanths"], "Citrus Fruit": ["citrus"],
    "City Wall": ["defensive wall", "fortification"], "Clouds": ["cloud"], "Coast": ["coast", "rocky shore"], "Coffee": ["coffee (drink)"],
    "Columns": ["column"], "Conference": ["academic conference"], "Cow": ["dairy cow"], "Dancing": ["dance"], "Donut": ["doughnut"],
    "Dove": ["pigeons and doves"], "Fern": ["ferns and horsetails", "fern"], "Football": ["american football", "gridiron football"],
    "Forklift": ["forklift truck"], "Fort": ["fortification"], "Fries": ["french fries"],
    "Horse Riding": ["equestrianism", "equestrian sport"], "Jewelry": ["jewellery"], "Kiwi": ["kiwifruit"],
    "Lavender": ["lavender", "english lavender"], "Lemon": ["lemon (plant)", "meyer lemon"], "Lime": ["lime (fruit)", "key lime"],
    "Mandarin": ["mandarin orange"], "Market": ["market", "marketplace"], "Motor Racing": ["motorsport", "auto racing"],
    "Nectarine": ["nectarine (fruit)"], "Nuts": ["nuts & seeds", "nut (food)"], "Omelet": ["omelette"],
    "Orange": ["orange (fruit)", "valencia orange"], "Organ": ["organ (musical instrument)", "pipe organ"],
    "Pagoda": ["pagoda", "chinese architecture"], "Pigeon": ["pigeons and doves"], "Plum": ["plum (fruit)"], "Pool": ["swimming pool"],
    "Pyramid": ["pyramid (structure)"], "Rock Formation": ["formation", "outcrop"], "Rollerskating": ["roller skates"],
    "Shop": ["shop", "retail"], "Shrine": ["shinto shrine"], "Skate Park": ["skatepark"], "Souffle": ["soufflé"],
    "Spiderweb": ["spider web"], "Square": ["town square", "plaza"], "Squash": [], "Theater": ["theatre", "theater (building)"],
    "Volleyball": ["volleyball (sport)", "beach volleyball"],
}
# Open Images calls newer buildings with columns this too.
UNSURE = {"Greek Temple", "Roman Ruins", "Roman Temple"}
# How many tags a photo gets at most, and how sure each has to be.
MOST, LIMIT = 6, 0.72
RIDGE = 1.5
# Nobody was asked about most tags. When one is among a photo's best, it counts
# as a no, but only a little, because it may be right.
UNASKED, WEIGHT = 30, 0.1
KIT = Path(__file__).parent / "../.."
DRAWN = ["lighthouse", "lake", "coffee", "balloons", "tulips", "sail"]


def fetch(url, file):
    if not file.exists():
        part = file.with_suffix(".part")
        urllib.request.urlretrieve(url, part)
        part.rename(file)
    return file


def numbers(weights, folder, ids):
    """What the model says about each photo."""
    file = folder / "numbers.npy"
    if not file.exists():
        model = SigLIP(weights)
        with ThreadPoolExecutor(16) as pool:
            files = list(pool.map(lambda name: fetch(PHOTO.format(name), folder / f"{name}.jpg"), ids))
        np.save(file, np.stack([model.picture(Image.open(photo)) for photo in files]))
    return np.load(file)


def answers(folder, ids, names):
    """Photo, tag and whether people said yes, one for each answer."""
    known = {code: name.lower() for code, name in csv.reader(fetch(LISTS["names.csv"], folder / "names.csv").open())}
    photos, yes, no = {name: index for index, name in enumerate(ids)}, {}, {}
    with fetch(LISTS["labels.csv"], folder / "labels.csv").open() as file:
        for photo, _, code, sure in list(csv.reader(file))[1:]:
            if photo in photos:
                (yes if float(sure) > 0 else no).setdefault(known.get(code), set()).add(photos[photo])
    result = []
    for tag, path in enumerate(names):
        name = path.split("/")[-1]
        words = [] if name in UNSURE else NAMES.get(name, {name.lower(), name.lower().rstrip("s")})
        good = set().union(*(yes.get(word, set()) for word in words))
        bad = set().union(*(no.get(word, set()) for word in words)) - good
        result += [(photo, tag, 1) for photo in sorted(good)] + [(photo, tag, 0) for photo in sorted(bad)]
    return np.array(result).T


def most(x):
    """Like the largest, but every number counts a bit."""
    top = x.max(1, keepdims=True)
    return np.log(np.exp(x - top).sum(1)) + top[:, 0]


def facts(scores, names):
    """Eight numbers for each photo and tag. `TagChooser` in the app works out the same."""
    order, all_ = np.sort(scores, 1), most(scores)[:, None]
    result = [scores, scores - order[:, -1:], scores - order[:, -5:-4], scores - all_]
    for part in (lambda path: path.split("/")[0], lambda path: path.rsplit("/", 1)[0]):
        group = np.unique([part(path) for path in names], return_inverse=True)[1]
        members = [scores[:, group == index] for index in range(group.max() + 1)]
        result += [np.stack([most(one) for one in members], 1)[:, group] - all_, scores - np.stack([one.max(1) for one in members], 1)[:, group]]
    return np.stack(result, -1)


def fit(x, tag, yes, weight, count):
    """Logistic regression, with something of its own for each tag."""
    mean, spread = np.average(x, 0, weight), x.std(0) + 1e-6
    a = np.zeros((len(x), 9 + count), np.float32)
    a[:, :8], a[:, 8], a[np.arange(len(x)), 9 + tag] = (x - mean) / spread, 1, 1
    ridge = np.full(a.shape[1], RIDGE)
    ridge[8] = 1e-6
    b = np.zeros(a.shape[1])
    for _ in range(25):
        p = 1 / (1 + np.exp(-np.clip(a @ b, -30, 30)))
        curve = (weight * (p * (1 - p) + 1e-6)).astype(np.float32)
        step = np.linalg.solve((a * curve[:, None]).T @ a + np.diag(ridge), a.T @ (weight * (yes - p)) - ridge * b)
        b += step
        if np.abs(step).max() < 1e-3:
            break
    weights = b[:8] / spread
    return weights, b[9:] + b[8] - weights @ mean


def main(weights, folder):
    folder = Path(folder)
    folder.mkdir(parents=True, exist_ok=True)
    ids = (Path(__file__).parent / "photos.txt").read_text().split()
    names = [path for path, words in tags() if words]
    words = unit(np.fromfile(FOLDER / "words.bin", np.int8).reshape(len(names), -1))
    scores = SCALE * unit(rounded(numbers(weights, folder, ids))) @ words.T + BIAS
    photo, tag, yes = answers(folder, ids, names)
    x = facts(scores, names).astype(np.float32)
    asked = np.zeros(scores.shape, bool)
    asked[photo, tag] = True
    more = np.argwhere(~asked & (scores >= np.sort(scores, 1)[:, -UNASKED][:, None]))
    # All that it learns from.
    photos, chosen = np.concatenate([np.stack([photo, tag], 1), more]).T
    said = np.concatenate([yes, np.zeros(len(more))])
    weight = np.concatenate([np.ones(len(yes)), np.full(len(more), WEIGHT)])

    # How good is it on photos that it hasn't seen?
    fold, sure = np.random.default_rng(0).integers(0, 5, len(ids)), np.zeros(scores.shape)
    for one in range(5):
        seen, rest = fold[photos] != one, fold == one
        slope, offset = fit(x[photos[seen], chosen[seen]], chosen[seen], said[seen], weight[seen], len(names))
        sure[rest] = 1 / (1 + np.exp(-(x[rest] @ slope + offset)))
    shown = (sure >= LIMIT) & (sure >= np.sort(sure, 1)[:, -MOST][:, None])
    right, wrong = (shown[photo, tag] & (yes == 1)).sum(), (shown[photo, tag] & (yes == 0)).sum()
    print(f"{len(ids)} photos, {len(yes)} answers, {len(np.unique(tag))} of {len(names)} tags have some")
    print(f"finds {right / (yes == 1).sum():.0%} of the confirmed tags, and {right / (right + wrong):.0%} of what it finds is confirmed")
    print(f"{shown.sum(1).mean():.1f} tags for each photo, none for {(~shown.any(1)).mean():.0%}")
    np.save(folder / "sure.npy", sure)

    slope, offset = fit(x[photos, chosen], chosen, said, weight, len(names))
    choice = {"limit": LIMIT, "most": MOST, "scale": SCALE, "bias": BIAS, "weights": slope.round(5).tolist(), "offsets": offset.round(3).tolist()}
    (FOLDER / "choice.json").write_text(json.dumps(choice, separators=(",", ":")) + "\n")
    write_known(weights, names, words, choice)


def write_known(weights, names, words, choice):
    """What the app's tests compare with: some drawn photos, and how sure their best tags are."""
    model, result = SigLIP(weights), []
    for name in DRAWN:
        own = rounded(model.picture(Image.open(KIT / f"Sources/GallerySample/Pictures/{name}.jpg")))
        x = facts(SCALE * unit(own)[None] @ words.T + BIAS, names)[0]
        sure = 1 / (1 + np.exp(-(x @ np.array(choice["weights"]) + np.array(choice["offsets"]))))
        best = np.argsort(-sure)[:10]
        result.append({"name": name, "numbers": base64.b64encode(own.tobytes()).decode(), "sure": {names[tag]: round(float(sure[tag]), 4) for tag in best}})
        print(name, [f"{names[tag]} {sure[tag]:.2f}" for tag in best[:4]])
    (KIT / "Tests/GalleryTagsTests/Numbers/pictures.json").write_text(json.dumps(result, indent=1) + "\n")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
