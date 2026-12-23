# Sculpt Tools

Stamps, face sets, automatic protection, mask tools and trimming in the Sculpt workspace. [Help](HELP.md) covers the basics of sculpting.

All of them are in the Sculpt panel on the right. Every change is one undo step.

## Brushes

| Brush | What it does |
| --- | --- |
| Layer | Raises the surface by one even height, however often a stroke crosses itself. Height is in Brush Settings. |
| Blob | Swells the surface into a round ball. |
| Fill | Raises hollows and leaves high spots alone. |
| Nudge | Pushes the surface along itself. |
| Slide Relax | Moves crowded points along the surface without changing the shape. |
| Multi-plane Scrape | Shaves two planes that meet in a ridge along the stroke. Set the ridge angle in Brush Settings. |
| Pose | Bends a limb around its joint. Drag the end of the limb. The brush size reaches from the pointer to the joint. |
| Face Set | Paints a face set. |

Pose finds the joint from the shape around the limb. Turn on **Stay inside the face set** to bend a whole painted set where it meets the rest.

With **Mirror left and right** and **Only the side facing me** both on, a stroke now reaches both halves alike. Earlier versions could leave out the far half when you looked from the side. Away from the middle this is exact for every brush except Cloth Fold. Clay Strips, Flatten and Scrape can differ slightly between the halves near the middle.

## Stamps

A stamp is a grayscale picture that shapes the brush. Light parts have the most effect, black has none.

1. Open **Stamp** and choose Pores, Cracks, Scales, Fabric, Rock or Skin, or **Choose a Picture** for one of your own.
2. Choose a placement:
   - **Repeat Upright** prints the picture again and again, always the same way up.
   - **Repeat and Follow the Stroke** turns each print with the stroke.
   - **Roll Along the Stroke** prints one continuous pattern, like a paint roller.
   - **Drag to Place One** puts down a single print. Press where it belongs and drag outward to set its size and turn.
3. Set the pattern size, the turn, the random turn and the spacing.

With **Mirror left and right**, stamps on the other side are mirrored too.

Pictures larger than 1024 pixels on a side are scaled down. Your own picture stays until you close the window. Saved brushes keep ready-made patterns only. Pose and Face Set do not use stamps. Brushes that follow the pointer, such as Grab, cannot place a stamp by dragging.

## Face sets

A face set is a colored part of the surface.

- **Paint:** choose the Face Set brush. Each stroke makes a new set, or choose a set in the list to paint more of it. Turn on **Remove sets instead of painting them** to erase.
- **Make Sets From** starts from the protected area, separate parts, texture cuts, sharp edges or materials.
- The eye hides or shows a set. The menu beside it grows, shrinks, removes or shows only that set. **Show All** brings everything back.

Brushes leave hidden parts alone. Hidden parts reappear in the other modes, in renders and in exports. Sets follow the surface when detail is added, when the object is trimmed and when it is rebuilt.

## Protecting areas

The Mask brush still protects what you paint. New in **Protect Areas**:

- **Draw an Outline** protects everything inside a lasso or a box, or frees it again.
- **Grow**, **Shrink**, **Soften** and **Sharpen** change the border. **Add Hollows** and **Add Edges** find grooves and ridges.
- **While you use a brush** keeps strokes inside the face set or the connected part where they start, and leaves open borders, hollows or raised edges alone. Pose uses only the first two, and Face Set none.
- **Make an Object** copies the protected faces into a new closed shape of the thickness you choose.

## Trim

Choose **Cut Away** or **Fill** under **Trim** and draw a lasso or a box over the sculpt. The outline goes straight through in the direction you look. With **Mirror left and right**, the other side is trimmed too. The shape stays closed. If a trim cannot leave a closed shape, MacPoly says why and changes nothing.

A trim needs a closed surface of triangles without skin weights or shape keys, because points along a cut would not follow the rig. An outline that crosses itself keeps its largest loop.

## Which sculpts can use what

| | Triangles | Detail copy | Detail levels |
| --- | --- | --- | --- |
| Brushes, stamps, protection, masks | Yes | Yes | Yes, above the base level |
| Face sets | Yes | Yes | Yes, up to 256 |
| Trim | Yes | Yes | No. The levels need their four-sided faces. Make a Detail Copy and trim that. |

On a detail copy, Layer, Pose and Face Set keep the points they find and add no detail.

A long, strong stroke in one spot can fold the four-sided faces of a detail level over themselves. The stroke is kept. Pictures, exports and detail copies show each folded face as two triangles. Such a project needs MacPoly 1.14.0 or later. Use Smooth to open the folds again.

## Speed

One dab may take 16 ms. On the Hazel sample, with mirroring on, 95 of 100 dabs took less than 3 ms with every brush, with stamps and with all protection. That holds for its detail level of 38,400 faces and for the same surface as 76,800 triangles. These are processor times of the dab alone, without the display. `Scripts/Parity/sculpt_tools.sh` measures them again.

## Files

Projects with face sets, or with saved brushes that use the newer options, need MacPoly 1.14 or later. Other projects are saved as before. Other file formats do not hold face sets. The export window says so, and hidden faces are exported with the rest.

## Automation

`mesh_sculpt_stroke` takes the new brushes, stamps and protection. `mesh_face_sets`, `mesh_sculpt_mask` and `mesh_sculpt_trim` do the rest. See [MCP](MCP.md).
