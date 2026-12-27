"""Apply Portrait Studio to either full Milestone 4 study via the scripting bridge."""
import macpoly

with macpoly.script("Rim-lit portrait", needs=["tools.run", "document.read", "document.edit"]) as scene:
    head = scene.find("Infinite • Lee Perry-Smith • CC BY 3.0 • via McGuire and Cardenas")
    scene.tools.studio_stage_scene(
        style="portraitRim", subject=head.id, left_eye=scene.find("Left iris").id,
        right_eye=scene.find("Right iris").id, view="threeQuarter", mute_other_lights=True,
    )
