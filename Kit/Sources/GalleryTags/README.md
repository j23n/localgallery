# GalleryTags

Finds tags for photos, with two models that know different things:

- **[SigLIP 2](https://github.com/google-research/big_vision/blob/main/big_vision/configs/proj/image_text/README_siglip2.md)** from Google (B/16 at 256 pixels, Apache 2.0) says how well words fit a picture. The app has only the half that looks at pictures, with 8 bits for each number: `App/Resources/SigLIP2.mlpackage`, 93 MB. Xcode compiles it into the app.
- **The classifier** that's part of the system knows plain things such as *Dog*, but few sights.

`TagChooser` decides which of SigLIP's tags are right, and `TagFinder` joins them with the classifier's.

## The files in `Tags/`

| File | What it has | Who writes it |
| --- | --- | --- |
| `tags.txt` | The tags in their groups, with words for SigLIP 2 and the classifier's labels | You |
| `words.bin` | What the words mean to SigLIP 2, 768 numbers for each tag | `tools/tag-model/tags.py` |
| `choice.json` | When a tag is right | `tools/tag-model/learn.py` |

`learn.py` learned from photos of [Open Images](https://storage.googleapis.com/openimages/web/index.html) whose tags people had confirmed or refused. Google publishes these answers under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The app has none of the photos.

## Changing the tags

1. Change `Tags/tags.txt`.
2. Run `Kit/tools/tag-model/make.sh <folder>`. It gets the model and the photos to learn from, into that folder.
3. Raise `ModelTagger.version`. Then the app works out the tags of every photo again, from the numbers it kept.

A tag keeps what a person said about it when it moves to another group, as long as its first and last part stay. With another model, raise `cluesVersion` too. Then the app looks at every photo again.
