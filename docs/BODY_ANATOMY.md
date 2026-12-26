# Shape a generated body

In the picture fitting sheet choose **Muscle tone**. Turn the character three quarters and check the shoulder caps, the rise of each calf and the contour at the knee. **Bare legs** removes the trouser folds. Pants keep the same proportions with softer relief. Height and leg length remain independent. Full hands retain their finger lengths, joints and nails while the knuckles and tendons become more pronounced.

At zero the original body remains unchanged. At higher values the slider also controls how strongly the elbows and knees retain their volume while bending. The four corrective shape keys follow their joints automatically. Scrub a walk or bend one knee near a right angle to see this. Mute **Knee bend.L**, **Knee bend.R**, **Elbow bend.L** or **Elbow bend.R** to compare with standard linear skinning. Reopen the project to continue editing the generated mesh, skin weights and corrective shapes. The original fitting slider is a creation control.

## Developer notes

Set `CharacterBody.muscleTone` between 0 and 1 before calling `NewFigure.add` or `DocumentSnapshot.characterCommand`. Use medium, high or highest detail. Zero is the API default. The base mesh carries the surface detail, and the character command adds the four corrective shapes and pose drivers even when face expressions are off. No additional bones or package fields are required.

The driver follows the solved joint after inverse kinematics. At full tone, it targets a 90° bend. The corrective counteracts linear blend shrinkage on the outside of each joint, fading toward the inner fold. It assumes the generated skin weights and linear skinning. After switching to dual quaternion skinning, changing the bind pose or extensively repainting weights, check the bend again and mute or adjust any unnecessary correction. Its purpose is local volume retention. It does not simulate muscle or soft tissue.

Run `PolyEvaluationTests/BodyAnatomyTests` to check the original topology and facial region, the rig, the four independent drivers and the distance from the shin pivot to the outside of a bent knee.

## Blender comparison

The Rowan study measured a point on the outside of the left knee, perpendicular to the bend axis. Start from the rest skeleton and clear stance overrides, disable IK, then apply the 90° rotation. With the same generated mesh, the radius was 59.490 mm at rest, 42.066 mm with linear weights and 59.490 mm with the corrective. Blender 5.3.0 independently evaluated the imported GLB armature and shape at 59.490, 42.066 and 59.490 mm respectively.

Run Blender in background with factory settings and scripts disabled, passing `--python-exit-code 1 -P Scripts/Parity/character_bend_blender.py -- <knees-folder>` from the evidence bundle. The directory contains Rowan.glb and knee.json. The Blender check activates the exported corrective at full weight manually. This does not certify the transfer of native drivers.
