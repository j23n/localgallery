# GalleryFaces

Finds faces with two models from the [OpenCV Zoo](https://github.com/opencv/opencv_zoo), turned into Core ML. Both may be part of an app that's sold.

| Model | What for | License |
| --- | --- | --- |
| [YuNet](https://github.com/opencv/opencv_zoo/tree/main/models/face_detection_yunet), `2026may` | Where faces are, with eyes, nose and mouth | MIT |
| [SFace](https://github.com/opencv/opencv_zoo/tree/main/models/face_recognition_sface), `2021dec` | 128 numbers that are alike for two photos of one person | Apache 2.0 |

`tools/face-models/models.sh` makes the files in `Models/`. Numbers of two different models can't be compared, so raise `FacePrints.version` with a new one. Then the app looks at every photo again.
