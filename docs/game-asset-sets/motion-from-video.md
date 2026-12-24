# Copying a move from a video: options that run on the Mac

Noted on 2026-12-23. Nothing was downloaded or tried. "To confirm" means that the license text itself still has to be read.

| Option | What it gives | License | Fit |
| --- | --- | --- | --- |
| Apple Vision, [DetectHumanBodyPose3DRequest](https://developer.apple.com/documentation/vision/detecthumanbodypose3drequest.md) | [17 joints in meters](https://developer.apple.com/videos/play/wwdc2023/111241/), measured from the hips | Part of macOS (14 for the older request, 15 for this one) | First choice: nothing to ship. No toes or fingers, one picture at a time, so feet need our own planting |
| MediaPipe Pose (BlazePose GHUM) | [33 points, in meters from the hips](https://developers.google.com/edge/mediapipe/solutions/vision/pose_landmarker), heels and toes included | [Model card](https://developers.google.cn/static/ml-kit/images/vision/pose-detection/pose_model_card.pdf) says Apache 2.0 | Second choice, because of the feet. A model to ship |
| [SAM 3D Body](https://github.com/facebookresearch/sam-3d) with [MHR](https://facebookresearch.github.io/MHR) | Whole body and hands from one picture | SAM License, reported to allow commercial use with limits; MHR reported as Apache 2.0. To confirm | Best quality, heavy |
| [GVHMR](https://huggingface.co/ryanrudes/gvhmr) and others built on SMPL | Motion over the ground | Weights for non-commercial research; [SMPL-X](https://smpl-x.is.tue.mpg.de/modellicense.html) forbids commercial products | Not usable for us |

Whatever finds the joints, `HumanBones`, the limb solver in `HumanMoves` and `MotionCheck` can do the rest: fit the move to the body at hand, plant the feet and judge the result.
