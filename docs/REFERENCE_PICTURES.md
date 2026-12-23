# Reference pictures

Reference pictures are drawings or photos you model from. They show in the 3D view while you work. They never appear in renders, the Render workspace, exported files, print checks or the size of the scene.

## Add a picture

Do one of these:

- Drop a picture from Finder on the window.
- Choose **Add**, then **Reference Picture**.
- Choose **File > Add Reference Pictures…**.

PNG, JPEG, HEIC and TIFF files work. You can add several at once. Each new picture faces you, is as tall as the model, and goes beside any picture that already faces the same way. MacPoly keeps a copy inside the project, so you can move or delete the original file.

Photos are turned upright. A picture longer than 4096 pixels is stored at that size. Files over 256 MB are refused, and so are pictures over 32,768 pixels on a side or 400 million pixels in all. A scene holds up to 64 pictures.

## Select, move and lock

Click a picture in the 3D view, or choose it under **Reference Pictures** at the bottom of the scene panel. Then use Move, Rotate and Scale as you do for objects. Scaling keeps the shape of the picture. Shift-D duplicates it and Delete removes it.

Use the lock to make clicks go past a picture. You can still choose a locked picture in the scene panel, but you must unlock it to change it. Use the eye to hide it.

## Settings

Select a picture to see its settings on the right.

- **Faces** turns it to the front, back, left, right, top or bottom.
- **Use This View** turns it to face you and moves it to the middle of the view.
- **Look Straight At It** moves the view instead.
- **Position** and **Rotation** take exact numbers.
- **Width** and **Height** are real sizes. They change together.
- **Opacity**, **Flip sideways** and **Flip upside down** change how it looks.
- **Behind the Model** keeps it behind everything. **In the Scene** gives it a real place, so it can cover the model.
- **Show only when looking straight at it** hides it while the view is at an angle.

## Set the real size

1. Select the picture and choose **Set Size from Two Points…**.
2. Click two points that you know the distance between, such as the centers of two wheels. The picture covers the model while you do this.
3. Type the real distance and choose **Set Size**.

The first point stays where it is. A third click starts over, and Esc stops.

## Drop other files

| File | What happens |
| --- | --- |
| A picture on a mesh | You choose between a reference picture and the color of that object. Several pictures together always become reference pictures. A color picture is also stored at up to 4096 pixels. |
| GLB, OBJ | The import sheet opens with the file chosen. |
| USDZ, USDA | The scene opens in a new window. |
| STL | The mesh is added to the scene, read in millimeters. |
| Blender project | The Blender inspection opens. |
| BVH | Motion Capture opens with the take loaded. |
| Other model formats | Exchange Profiles opens with the file checked. |
| `.macpoly` | The project opens. |

You can drop up to 64 files together. Sheets open one after another. A file that MacPoly cannot use is refused, and the line at the bottom of the window says why.

## Use pictures from another app

The MCP tool `scene_reference_picture` can list, add, update, calibrate, duplicate and remove pictures. Lengths are in meters. Points for `calibrate` run from `[0, 0]` at the top left of the picture to `[1, 1]` at the bottom right.

## Limits

- Exporting a scene that has reference pictures says that the pictures stay in MacPoly.
- A project with reference pictures needs MacPoly 1.13 or later. Other projects are saved as before.
- A see-through material does not cover a picture that is set to stay behind the model.
- Animation does not move pictures.
