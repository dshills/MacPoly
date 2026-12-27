# Give Theo a wink

[![A close-up of Theo with his left eye closed and his right eye open](../assets/Theo-wink.png)](../assets/Theo-wink.mp4)

[Watch the wink](../assets/Theo-wink.mp4) in a styled portrait of Theo. The clip uses MacPoly’s software preview. To try the gesture yourself, start with the Theo preset and set three poses. Two hold the eyes open. The one between them closes a single lid.

## Frame the face

1. In the document you want to use, open **File → Character Studio…**. Choose **Theo** under **Presets**.
2. In **Body → Sliders**, use **Medium** or **High** detail. Turn on **Surface → Portrait materials** and choose **Portrait** above the preview.
3. Open **View** and switch **Show portrait materials** off and on. Look at the iris and the highlight across the eye. This switch only changes the preview. The setting under **Surface** is the one you save. After insertion, you can also [adjust skin scattering](../REAL_MATERIALS.md#skin-at-portrait-scale) in the scene.

## Set three poses

Open **Expression → Performance**, choose **Wave** and pause playback. Start with the two ends so you can see how quickly the lid closes and opens.

| Frame | What to do | What to look for |
| --- | --- | --- |
| **9** | Click **Add pose**, **Use base**, then **Copy**. | Both eyes are open. |
| **21** | Click **Paste**. | Theo returns to the same expression. |
| **15** | Click **Add pose**, then **Blink**. Move **Eyelid R** back to **0**. | Only Theo’s left eye closes. Facing him, you see it on your right. |

Step through frames **12**, **15** and **18**. The solid gold line shows the left lid closing and opening. The dashed gold line stays flat. If the lashes fit both lids, they move with them. For a quicker wink, repeat the exercise with the open poses at frames 12 and 18.

The first facial pose you add takes over from automatic blinking for this clip. Delete all three poses to bring automatic blinks back.

## Check the rest of the shot

- **Hair** — Save the short cut first. Under **Hair**, choose **Use Layered cut for combing**. This replaces Theo’s sculpted cut. Switch to **Guides**, select a layer and lock one guide with the padlock. Move the tip of a neighboring guide away from the eye. Leave the locked guide out of the selection.
- **Clothing** — Try a fitted shirt and watch the shoulder as the hand goes up. If the sleeve cuts through the arm with motion off, check the fit first.

For a second take, choose **Body → Dynamics → Add Natural v1**. This [adds missing motion groups](../CHARACTER_STUDIO.md#check-movement-in-clothes) and keeps any groups you switched off. Try **Idle** with a fitted shirt, then **Run** with trousers. Compare the same frame with one group on and off. Return to **Wave** for the wink.

## Keep the version you need

| To keep… | Choose… |
| --- | --- |
| The editable face, guide locks and poses | **Save** in Studio. Reopen the `.mpcharacter` file to make another version. A saved portrait uses recipe version 7. |
| A figure to light, sculpt and animate | **Add to Scene**, then save the `.macpoly` scene. Each insertion makes a separate figure. Later scene edits stay in that scene. |
| A rigged animation for another app | Keep **Wave** selected and choose **Export GLB**. Studio reopens the result to check the rig, weights, expressions and motion. Review the report before saving. |

GLB keeps the fitted haircut and animated lashes. Individual hair fibers and the exact skin and eye shading stay in MacPoly. If a custom groom blocks export, keep the original and simplify the hair in a separate copy.

## Try it with an agent or script

Use [Character Studio’s motion keys](../CHARACTER_STUDIO_MCP.md#motion-keys) to check the gesture before adding anything to the scene. This [Python example](../SCRIPTING.md#in-the-app) prints the frame, left lid and right lid. The left lid goes from **0** to **0.5**, **1**, **0.5** and back to **0**. The right lid stays at **0**.

```python
import macpoly

with macpoly.script("Theo waves", needs=["tools.run"]) as scene:
    studio = scene.tools
    draft = studio.character_studio_recipe(preset="Theo", changes={"motion": "wave"})
    for frame, left in [(9, 0), (21, 0), (15, 1)]:
        draft = studio.character_studio_keys(
            recipe=draft["recipe"], track="face", action="add",
            frame=frame, cue={"lidL": left, "lidR": 0})
    for frame in (9, 12, 15, 18, 21):
        pose = studio.character_studio_keys(
            recipe=draft["recipe"], track="face", frame=frame)
        print(frame, pose["sample"]["lidL"], pose["sample"]["lidR"])
```

Over MCP, use the same tool names and pass the returned `recipe` to each call. To save the portrait look, set `portraitMaterials` to true inside `changes` when you create the draft. Pass the returned recipe to `character_studio_preview` twice at the same frame. Omit the override for the first picture, then pass `portraitMaterials: false` over MCP or `portrait_materials=False` in Python. Both pictures come from the same saved settings.

[Compare previews in Python](../CHARACTER_STUDIO_MCP.md#preview-and-measure-before-insertion) · [Review a GLB](../CHARACTER_STUDIO_MCP.md#review-a-rigged-glb) · [Character Studio controls](../CHARACTER_STUDIO.md) · [Illustrated reference](reference/people.md)
