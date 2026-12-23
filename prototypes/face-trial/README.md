# Face trial

Shows how well faces in your photos sort into people. It compares two ways to find faces, YuNet and Apple's Vision, and two models that tell people apart, SFace and AuraFace.

You need a Mac with macOS 26 and Xcode 26. Run it on a folder of photos:

```sh
prototypes/face-trial/run.sh ~/Pictures/Trial
```

It uses the app's own models and downloads nothing. To compare them with AuraFace too, run `prototypes/face-trial/tools/auraface.sh` once, which gets 261 MB and needs Python 3.11.

It reads at most 3,000 photos, spread over the folder. Give another number after the folder for more or fewer.

A page opens with the groups. Choose a method and move the slider: each box should be one person, and each person should have one box. The end of the page has the faces that only one of the finders found, and the times.

**It only reads the photos, and nothing leaves the Mac.** The page and small pictures of the faces are in `report/`, which Git ignores. Delete the folder when you're done.

## What to pick photos for

A few hundred photos of people you know are enough. Take several years, with children, siblings, people in profile or lying down, and groups.

## Licenses

| Model | License | From |
| --- | --- | --- |
| YuNet | MIT | [OpenCV Zoo](https://github.com/opencv/opencv_zoo/tree/main/models/face_detection_yunet) |
| SFace | Apache 2.0 | [OpenCV Zoo](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface) |
| AuraFace | Apache 2.0 | [fal](https://huggingface.co/fal/AuraFace-v1) |
