// Written by Scripts/scripting/generate.py from Schemas/scripting-v1.json. Do not edit.
// Part of macpoly.hpp.
#pragma once

// What a script can ask for. Join them with |.
inline constexpr unsigned ReadDocument = MP_READ_DOCUMENT;
inline constexpr unsigned EditDocument = MP_EDIT_DOCUMENT;
inline constexpr unsigned ReadMesh = MP_READ_MESH;
inline constexpr unsigned EditMesh = MP_EDIT_MESH;
inline constexpr unsigned ReadMaterial = MP_READ_MATERIAL;
inline constexpr unsigned EditMaterial = MP_EDIT_MATERIAL;
inline constexpr unsigned ReadModifier = MP_READ_MODIFIER;
inline constexpr unsigned EditModifier = MP_EDIT_MODIFIER;
inline constexpr unsigned RunTools = MP_RUN_TOOLS;

// Every command by its own name.
class Commands {
public:
    mp_scene *raw = nullptr;

    /// Lists what this build of MacPoly supports.
    mp_capabilities_result capabilities() const { auto result = mp_cmd_capabilities(raw); check(raw); return result; }
    /// Lists the objects in the project, one page at a time.
    mp_objects_list_result objects_list(mp_objects_list_fields fields) const { auto result = mp_cmd_objects_list(raw, fields); check(raw); return result; }
    /// Reads one object's name, position, rotation, scale and parent.
    mp_object_get_result object_get(mp_object_get_fields fields) const { auto result = mp_cmd_object_get(raw, fields); check(raw); return result; }
    /// Adds a basic shape around its origin. size is its width, height and depth in meters, with the height 0 for a plane or circle. Without it each is 2 m wide, and a cube, sphere, cylinder or cone is 2 m high. A torus is 2.5 m wide and 0.5 m high.
    mp_object_add_result object_add(mp_object_add_fields fields) const { auto result = mp_cmd_object_add(raw, fields); check(raw); return result; }
    /// Renames an object.
    void object_rename(mp_object_rename_fields fields) const { mp_cmd_object_rename(raw, fields); check(raw); }
    /// Moves, turns or scales an object. Values replace the current ones. degrees turn it around x, y and z, and rotation is a quaternion: give one of them.
    void object_transform(mp_object_transform_fields fields) const { mp_cmd_object_transform(raw, fields); check(raw); }
    /// Puts an object under a parent, or takes it out when there is no parent.
    void object_parent(mp_object_parent_fields fields) const { mp_cmd_object_parent(raw, fields); check(raw); }
    /// Shows or hides objects in the view.
    void object_visibility(mp_object_visibility_fields fields) const { mp_cmd_object_visibility(raw, fields); check(raw); }
    /// Locks objects so that they cannot be changed, or unlocks them.
    void object_lock(mp_object_lock_fields fields) const { mp_cmd_object_lock(raw, fields); check(raw); }
    /// Moves objects into a collection.
    void object_collection(mp_object_collection_fields fields) const { mp_cmd_object_collection(raw, fields); check(raw); }
    /// Sets the same values on many objects. Settings that are left out stay as they are on each. Objects without that part are named in skipped.
    mp_objects_set_result objects_set(mp_objects_set_fields fields) const { auto result = mp_cmd_objects_set(raw, fields); check(raw); return result; }
    /// Puts a material on many objects, or changes the materials they have. A material changes on every object that uses it.
    mp_objects_material_result objects_material(mp_objects_material_fields fields) const { auto result = mp_cmd_objects_material(raw, fields); check(raw); return result; }
    /// Changes one kind of modifier on many objects. Index counts from 0 among those of that kind.
    mp_objects_modifier_result objects_modifier(mp_objects_modifier_fields fields) const { auto result = mp_cmd_objects_modifier(raw, fields); check(raw); return result; }
    /// Orders, groups and parents rows of the scene list: before or after another row, or inside a collection or object. Nothing moves in the scene.
    void scene_arrange(mp_scene_arrange_fields fields) const { mp_cmd_scene_arrange(raw, fields); check(raw); }
    /// Deletes objects and keeps their children.
    void object_remove(mp_object_remove_fields fields) const { mp_cmd_object_remove(raw, fields); check(raw); }
    /// Lists the collections in the project, one page at a time.
    mp_collections_list_result collections_list(mp_collections_list_fields fields) const { auto result = mp_cmd_collections_list(raw, fields); check(raw); return result; }
    /// Adds a collection, inside another one if you name it.
    mp_collection_add_result collection_add(mp_collection_add_fields fields) const { auto result = mp_cmd_collection_add(raw, fields); check(raw); return result; }
    /// Renames, moves, shows, hides or locks a collection.
    void collection_set(mp_collection_set_fields fields) const { mp_cmd_collection_set(raw, fields); check(raw); }
    /// Lists the selected objects. The last one is active.
    mp_selection_get_result selection_get() const { auto result = mp_cmd_selection_get(raw); check(raw); return result; }
    /// Selects objects. The last one becomes active.
    mp_selection_set_result selection_set(mp_selection_set_fields fields) const { auto result = mp_cmd_selection_set(raw, fields); check(raw); return result; }
    /// Reads one number, such as translation.x.
    mp_property_get_result property_get(mp_property_get_fields fields) const { auto result = mp_cmd_property_get(raw, fields); check(raw); return result; }
    /// Sets one number, such as translation.x.
    mp_property_set_result property_set(mp_property_set_fields fields) const { auto result = mp_cmd_property_set(raw, fields); check(raw); return result; }
    /// Reads the geometry of an object.
    mp_mesh_read_result mesh_read(mp_mesh_read_fields fields) const { auto result = mp_cmd_mesh_read(raw, fields); check(raw); return result; }
    /// Adds an object with its own geometry.
    mp_mesh_add_result mesh_add(mp_mesh_add_fields fields) const { auto result = mp_cmd_mesh_add(raw, fields); check(raw); return result; }
    /// Replaces the geometry of an object.
    mp_mesh_replace_result mesh_replace(mp_mesh_replace_fields fields) const { auto result = mp_cmd_mesh_replace(raw, fields); check(raw); return result; }
    /// Moves the points of a mesh without changing its faces.
    void mesh_positions(mp_mesh_positions_fields fields) const { mp_cmd_mesh_positions(raw, fields); check(raw); }
    /// Runs one mesh operation, such as extrude or bevel, on part of a mesh. Pick the part in words with part. Which part, in words: top, bottom, left, right, front, back or sides, also with rim, as in "top rim". "vertical edges", "sharp edges", "open edges", "edges between top and sides", "faces facing up", "upper half", "above 80%", "material Oak", "group Lip", "bone Head", "near Handle within 0.02". Join with and, narrow with on, leave out with except. Front is +Z in the object's own axes.
    mp_mesh_edit_result mesh_edit(mp_mesh_edit_fields fields) const { auto result = mp_cmd_mesh_edit(raw, fields); check(raw); return result; }
    /// Brings a mesh down to a number of triangles and keeps its outline, maps, materials and bone weights.
    mp_mesh_reduce_result mesh_reduce(mp_mesh_reduce_fields fields) const { auto result = mp_cmd_mesh_reduce(raw, fields); check(raw); return result; }
    /// Lists the UV maps and color layers of a mesh.
    mp_mesh_layers_result mesh_layers(mp_mesh_layers_fields fields) const { auto result = mp_cmd_mesh_layers(raw, fields); check(raw); return result; }
    /// Adds a UV map or color layer and makes it the one to edit. A UV map starts as a copy of the present one.
    mp_mesh_add_layer_result mesh_add_layer(mp_mesh_add_layer_fields fields) const { auto result = mp_cmd_mesh_add_layer(raw, fields); check(raw); return result; }
    /// Renames or moves a UV map or color layer, or makes it the one to edit or to render.
    void mesh_set_layer(mp_mesh_set_layer_fields fields) const { mp_cmd_mesh_set_layer(raw, fields); check(raw); }
    /// Removes a UV map or color layer.
    void mesh_remove_layer(mp_mesh_remove_layer_fields fields) const { mp_cmd_mesh_remove_layer(raw, fields); check(raw); }
    /// Paints the colors that a mesh carries itself, along a line of places on its surface in world meters. No image or UV map is needed. Colors are linear. paletteColor names a color of the palette instead. wholeFaces gives each face one flat color.
    mp_mesh_paint_colors_result mesh_paint_colors(mp_mesh_paint_colors_fields fields) const { auto result = mp_cmd_mesh_paint_colors(raw, fields); check(raw); return result; }
    /// Fills a mesh, or some of its faces, with one linear color.
    void mesh_fill_colors(mp_mesh_fill_colors_fields fields) const { mp_cmd_mesh_fill_colors(raw, fields); check(raw); }
    /// Splits the faces of cloth or a soft body that has too few to bend.
    mp_physics_refine_result physics_refine(mp_physics_refine_fields fields) const { auto result = mp_cmd_physics_refine(raw, fields); check(raw); return result; }
    /// Adds a light. The strength of a directional light is in lux and starts at 5. A point light starts at 50 and a spot at 80, in candela. An area light starts at 18, and is 2 m by 1.5 m.
    mp_light_add_result light_add(mp_light_add_fields fields) const { auto result = mp_cmd_light_add(raw, fields); check(raw); return result; }
    /// Changes a light. Settings that are left out stay as they are.
    void light_set(mp_light_set_fields fields) const { mp_cmd_light_set(raw, fields); check(raw); }
    /// Adds a camera. Pictures use it from then on, unless active is false.
    mp_camera_add_result camera_add(mp_camera_add_fields fields) const { auto result = mp_cmd_camera_add(raw, fields); check(raw); return result; }
    /// Changes a camera, or makes it the one that pictures use. Settings that are left out stay as they are.
    void camera_set(mp_camera_set_fields fields) const { mp_cmd_camera_set(raw, fields); check(raw); }
    /// Points a light or a camera at a place. Other objects turn the side to it that faces away from you in the front view.
    void object_look_at(mp_object_look_at_fields fields) const { mp_cmd_object_look_at(raw, fields); check(raw); }
    /// Adds a box of smoke, fire or fog, on the ground unless you place it. Fog shows at once. Smoke and fire need an emitter and the tool volume_bake.
    mp_volume_add_result volume_add(mp_volume_add_fields fields) const { auto result = mp_cmd_volume_add(raw, fields); check(raw); return result; }
    /// Changes smoke, fire or fog. Settings that are left out stay as they are. With a new size, keep names sides of the box that stay in place.
    void volume_set(mp_volume_set_fields fields) const { mp_cmd_volume_set(raw, fields); check(raw); }
    /// Lets a mesh give off smoke or fire, or changes how it does.
    void volume_emitter(mp_volume_emitter_fields fields) const { mp_cmd_volume_emitter(raw, fields); check(raw); }
    /// Lets smoke or fire flow around a mesh.
    void volume_obstacle(mp_volume_obstacle_fields fields) const { mp_cmd_volume_obstacle(raw, fields); check(raw); }
    /// Takes a mesh out of the emitters and obstacles of smoke or fire.
    void volume_remove_source(mp_volume_remove_source_fields fields) const { mp_cmd_volume_remove_source(raw, fields); check(raw); }
    /// Lets a mesh give off particles, or changes them. A starter sets everything at once, and settings change it further.
    void particles_set(mp_particles_set_fields fields) const { mp_cmd_particles_set(raw, fields); check(raw); }
    /// Stops a mesh from giving off particles.
    void particles_remove(mp_particles_remove_fields fields) const { mp_cmd_particles_remove(raw, fields); check(raw); }
    /// Adds wind, a vortex, an attraction or turbulence. With nearID it stands beside that object, and wind blows toward it.
    mp_force_add_result force_add(mp_force_add_fields fields) const { auto result = mp_cmd_force_add(raw, fields); check(raw); return result; }
    /// Changes a force, or turns an empty object into one.
    void force_set(mp_force_set_fields fields) const { mp_cmd_force_set(raw, fields); check(raw); }
    /// Makes a force a plain empty object again.
    void force_remove(mp_force_remove_fields fields) const { mp_cmd_force_remove(raw, fields); check(raw); }
    /// Breaks a closed mesh into solid pieces that are ready for physics, and hides the original.
    mp_shatter_break__result shatter_break_(mp_shatter_break__fields fields) const { auto result = mp_cmd_shatter_break_(raw, fields); check(raw); return result; }
    /// Changes the strength or the mass of shattered pieces that hold together. Name a piece or the original.
    void shatter_set(mp_shatter_set_fields fields) const { mp_cmd_shatter_set(raw, fields); check(raw); }
    /// Deletes the pieces and brings the original back as it was.
    mp_shatter_restore_result shatter_restore(mp_shatter_restore_fields fields) const { auto result = mp_cmd_shatter_restore(raw, fields); check(raw); return result; }
    /// Lists the armatures in the project.
    mp_rigs_list_result rigs_list() const { auto result = mp_cmd_rigs_list(raw); check(raw); return result; }
    /// Puts objects on a bone, such as a sword in a hand. They stay where they are, move onto the bone when place is bone, or go into the closed hand when place is hand.
    mp_object_attach_to_bone_result object_attach_to_bone(mp_object_attach_to_bone_fields fields) const { auto result = mp_cmd_object_attach_to_bone(raw, fields); check(raw); return result; }
    /// Lets a bone take objects from a frame on.
    mp_object_pick_up_result object_pick_up(mp_object_pick_up_fields fields) const { auto result = mp_cmd_object_pick_up(raw, fields); check(raw); return result; }
    /// Lets go of objects from a frame on. They stay where they are at that frame.
    mp_object_let_go_result object_let_go(mp_object_let_go_fields fields) const { auto result = mp_cmd_object_let_go(raw, fields); check(raw); return result; }
    /// Takes objects off their bone for the whole animation, and leaves them where they are at the frame.
    mp_object_detach_from_bone_result object_detach_from_bone(mp_object_detach_from_bone_fields fields) const { auto result = mp_cmd_object_detach_from_bone(raw, fields); check(raw); return result; }
    /// Lists the bones, bone groups, saved poses, IK chains and driven shapes of an armature.
    mp_rig_get_result rig_get(mp_rig_get_fields fields) const { auto result = mp_cmd_rig_get(raw, fields); check(raw); return result; }
    /// Deletes an armature. Meshes bound to it keep their shape.
    void rig_remove(mp_rig_remove_fields fields) const { mp_cmd_rig_remove(raw, fields); check(raw); }
    /// Protects the weights of a bone from changes, or frees them.
    void rig_lock_bone(mp_rig_lock_bone_fields fields) const { mp_cmd_rig_lock_bone(raw, fields); check(raw); }
    /// Reads which bones move each point of a mesh. joints and weights hold four numbers for each point, in the order of mesh.read, and joints counts the bones from 0. When points follow more than four bones, moreJoints and moreWeights hold four more numbers for each point.
    mp_rig_get_weights_result rig_get_weights(mp_rig_get_weights_fields fields) const { auto result = mp_cmd_rig_get_weights(raw, fields); check(raw); return result; }
    /// Sets exact weights in the form that rig.getWeights gives. indices names some points, counted from 0, and the others keep theirs. Without it there are weights for every point. moreJoints and moreWeights are for points with five to eight bones, and leaving them out gives each point up to four.
    mp_rig_set_weights_result rig_set_weights(mp_rig_set_weights_fields fields) const { auto result = mp_cmd_rig_set_weights(raw, fields); check(raw); return result; }
    /// Takes bones away for a game, in one undo step. What they pulled on goes to the bones around them that move most alike, and every clip keeps its look. Without count, all the bones that are named go. With count, at most that many of them stay, and MacPoly removes the ones that show the least. shift says how far the surface moves at most, in meters, and is missing when no clip moves the armature. Bones that a goal, a grip or an attached object needs are refused.
    mp_rig_reduce_bones_result rig_reduce_bones(mp_rig_reduce_bones_fields fields) const { auto result = mp_cmd_rig_reduce_bones(raw, fields); check(raw); return result; }
    /// Puts a bone under another bone without moving it. Leave parentBoneID out for a root bone.
    void rig_parent_bone(mp_rig_parent_bone_fields fields) const { mp_cmd_rig_parent_bone(raw, fields); check(raw); }
    /// Copies a bone and those below it to the other side.
    mp_rig_mirror_bone_result rig_mirror_bone(mp_rig_mirror_bone_fields fields) const { auto result = mp_cmd_rig_mirror_bone(raw, fields); check(raw); return result; }
    /// Changes the groups that color and hide bones for the person who poses. ready adds groups for body, arms, legs and more next to the ones that are there, colors gives groups their colors while none has one, showAll shows every bone, and add, update and remove work on one group. bones replaces what is in the group. Hidden bones keep working.
    mp_rig_group_result rig_group(mp_rig_group_fields fields) const { auto result = mp_cmd_rig_group(raw, fields); check(raw); return result; }
    /// Deletes a saved pose.
    void rig_remove_pose(mp_rig_remove_pose_fields fields) const { mp_cmd_rig_remove_pose(raw, fields); check(raw); }
    /// Hands bones over to IK (value 1) or back to their own turns (value 0) without a jump.
    void rig_match_ik(mp_rig_match_ik_fields fields) const { mp_cmd_rig_match_ik(raw, fields); check(raw); }
    /// Removes an IK chain.
    void rig_remove_ik(mp_rig_remove_ik_fields fields) const { mp_cmd_rig_remove_ik(raw, fields); check(raw); }
    /// Lets the turn of a bone bring in a shape. Without a rotation, the bone's present pose brings it in fully. Set enabled to false to stop.
    void rig_drive_shape(mp_rig_drive_shape_fields fields) const { mp_cmd_rig_drive_shape(raw, fields); check(raw); }
    /// Adds a character with bones, weights, colors and ready moves. Its feet stay flat and do not slide. The detail goes from lowPoly, about 820 triangles, to highest, with separate fingers and about 250,000. The face gets shape keys with the names of ARKit, such as eyeBlinkLeft and jawOpen, unless expressions is false, and blinks by itself unless blinks is false. The faceStyle anime gives a drawn face on a grown-up body, which character.face can shape. From medium detail on, hands is full, with a bone for every finger joint, unless you choose simple. Colors are linear.
    mp_character_add_result character_add(mp_character_add_fields fields) const { auto result = mp_cmd_character_add(raw, fields); check(raw); return result; }
    /// Gives a character hair that follows its head and goes out to games with it, or changes hair that this command made. Use the ID of that hair to change it. Leave out what should stay. Locks are solid and suit low-poly characters, cards are strips with a picture of strands, and strands are fine hairs for pictures, which games do not get. Color is linear. twin_braids, flowing, layered, high_ponytail, ribbon_braids are drawn in layers of pointed locks and braids. The reply lists their layers, and layers changes them: {name, rename, like, remove, kind: locks, braid or bow, guides, traced, mirrored, ribbon, seed, locks, length, width, thickness, taper, fold, smoothing, bend, twist, curl, split, strays, spread, bunch, mess, depth, gaps, shine, plaits, lines, roundness, tuft}. A new name makes a layer from guides, or from the layer named in like. Braids and long locks get bones of their own. swing goes from 0, fixed to the head, to 1, and stiffness from 0, loose, to 1, springy. overEyes is how much of the eyes the hair may cover: at 0 every lock ends above them or bends around them, also on a head with other eyes, and 1 lets it fall as drawn. A new drawn style has 0.3. shineHeight is how high the band of light runs, from 0 over the fringe to 1 near the top, shineStrength how bright it is, from 0 like the hair to 1 white, and darkness how dark gaps, roots and undersides are, from 0 like the hair to 1 black. The band is as wide as shine says in each layer, and gaps opens dark gaps between its locks. ribbonColor colors the ribbons. Drawn hair starts with clean tones and ink lines, which material settings can change. A guide is a list of points [x, y, z] from root to tip. 1 is the height of the head, 0 its middle, x goes to its left, y up and z to the face. To draw hair after a picture, say in picture where its head stands: {center: [x, y] in pixels from the upper left corner, size: pixels from chin to crown, turn, nod, lean in degrees}. Then traced takes lines over the picture instead of guides, with points [x, y], [x, y, lift] or [x, y, lift, depth]. They lie lift over the skin, 0.1 unless given, or at a depth toward whoever looks, counted from the middle of the head, for hair that hangs free. locks: How many locks follow each guide. length: How long the hair is, as a share of its guides. 1 ends where they end. On a bow, sets the length of the tails. width: Half the width of a lock or braid, or the size of a bow. 1 is the height of the head. thickness: How thick a lock, braid or bow loop is. 1 is the height of the head. taper: 0 stays wide and closes in a short point, 1 narrows all the way. fold: Soften the bow loops, deepen the pleats and let one tail fall farther. smoothing: Round the turns of a lock and add detail along its curve. 0 follows the original guide. The root and tip stay in place. bend: How far a lock swings to one side and back on its way. twist: How often a lock turns around itself. A braid turns its front to one side instead: 0.25 is a quarter turn. curl: 0 is straight, 1 winds in ringlets. split: Into how many points the tip of a lock divides. strays: Fine strands that leave each guide and go their own way. spread: How far the locks of a guide lie apart at the root. bunch: How far the locks of a guide come together at the tip. mess: How far the locks differ in length and place. depth: How much of the hair takes the darker tone: roots, undersides and locks below others. gaps: How wide the dark gaps between locks are. They begin wide at the root and run out toward the tip. shine: How tall the band of light across the locks is. 0 leaves it out. plaits: How often the strands of a braid cross. lines: How densely fine drawn lines run along each strand of a braid. They add no triangles. roundness: How round the links of a braid are. 0 takes the fewest triangles, for games, and 1 is for pictures from close by. tuft: How long the loose end of a braid is. 1 is the height of the head.
    mp_character_hair_result character_hair(mp_character_hair_fields fields) const { auto result = mp_cmd_character_hair(raw, fields); check(raw); return result; }
    /// Shapes the face of a character that was added with faceStyle anime, or gives it a look. Changes made by hand stay. Each setting goes from -1 to 1, and 0 is the plain style. The settings are faceLength, faceWidth, jaw, chin, cheeks, definition, eyeWidth, eyeHeight, eyeTilt, eyeSpacing, eyeLevel, upperLid, lashes, lashTips, lowerLashes, iris, highlight, browHeight, browTilt, browArch, browThickness, noseSize, noseLevel, noseShade, mouthWidth, mouthLevel, lips, lipColor, blush. A preset is a face to start from, and the settings change it further. What is not named stays, unless reset or a preset is given. The amount of a look goes from 0 to 1.
    mp_character_face_result character_face(mp_character_face_fields fields) const { auto result = mp_cmd_character_face(raw, fields); check(raw); return result; }
    /// Lets a face blink by itself about every four seconds, or stops it with enabled set to false. The mesh needs a shape that closes the eyes, with blink in its name. New characters blink already.
    mp_character_blink_result character_blink(mp_character_blink_fields fields) const { auto result = mp_cmd_character_blink(raw, fields); check(raw); return result; }
    /// Gathers cloth into folds around a character: a layered skirt at the waist, a frilled collar at the neck, puffed sleeves, or cuffs at the wrists. It fits every body and its clothes, and moves with the bones. Put clothes on first. Use the ID of a ruffle to change it, and leave out what should stay. Settings: style (layeredSkirt, cardSkirt, overskirt, heavyCloth, coatTails, collar, sleeves, cuffs, a finished look to begin with), layers (1 to 8), length (0.3 to 2), fullness (1.1 to 4), depth (0 to 1), evenness (0 to 1), flare (0 to 1), rise (0 to 0.8), opening (0 to 0.92), points (0 to 1), facing (-180 to 180), slit (0 to 0.9), spread (0.15 to 1), top (0.15 to 0.8), start (-0.5 to 3), lift (0 to 1), swirl (-1 to 1), gathers (0 to 1), creases (0 to 1), waves (0 to 1), laceDepth (0.2 to 1.5), bloomersLength (0.8 to 1.9), tails (0 to 0.9), border (0 to 1), over (0 to 9), swing (0 to 1), stiffness (0 to 1), symbolSize (0.5 to 1.4), symbolRows (0 to 1), edge (plain, folded, lace), print (none, cardSuits, trim, dots, stripes, checks), symbols (texts such as heart 1 -20 0.5 0.8 for the symbol, its tier, angle, height and size), stitches (true or false), bloomers (true or false, short ones under a skirt that keep hips and upper thighs covered), color and trim (linear red, green, blue), seed, and triangles as a limit, where 0 takes it away.
    mp_character_ruffle_result character_ruffle(mp_character_ruffle_fields fields) const { auto result = mp_cmd_character_ruffle(raw, fields); check(raw); return result; }
    /// Poses the fingers of a character with full hands, or closes them around the object gripID until each finger touches it. pose is blended with toward by amount, from 0 to 1. curl, spread and thumb go on top, from -1 to 1. Without a clip the pose holds in the still pose and in every clip that moves these fingers. With a clip and a frame it sets one key. With gripID the palm goes to the object first: what a hand carries settles into it and keeps its direction, and to anything else the hand moves with its arm. The pose hip lays the palm on the side of the waist, in the clip, or in the still pose without one. wrist false moves only the fingers. grasp says how to hold gripID: pinch between the tips of thumb and index finger, between with index and middle finger, around with the whole hand, or auto, which pinches what is thinner than about a centimeter. With a pinch, curl and spread move only the free fingers.
    mp_character_hands_result character_hands(mp_character_hands_fields fields) const { auto result = mp_cmd_character_hands(raw, fields); check(raw); return result; }
    /// Dresses a character in clothes that fit its body, bend with it and go out to games with it. Name an outfit, or pieces: trousers, shirt, boots, jacket, hat, gloves. What it wears already stays on, unless replace is true. The settings change the pieces that are named, or all it wears. bootShape heeled gives boots a block heel, a slim ankle and a worn toe. shirtShape blouse gives a shirt a tucked hem and gathered button front. Colors are linear.
    mp_character_dress_result character_dress(mp_character_dress_fields fields) const { auto result = mp_cmd_character_dress(raw, fields); check(raw); return result; }
    /// Puts belts, straps, cuffs and boot lacing on a character, over its clothes. They bend with it and go out to games with it. Dress it first. strapSet adds a ready set. strap adds one strap, or changes the one that id names; an unused id becomes the new strap's. What is left out stays. remove takes off that strap, or all. strap is {name, form, part, height, span, sweep, tilt, lean, turn, points, closed, width, thickness, edge, overlap, holes, stitched, eyelets, bow, panels, dip, fittings, leather, metal, thread, detail}. form is strap or lacing or corset or sole. part is neck, chest, waist, hips, corset, left_upper_arm, right_upper_arm, left_forearm, right_forearm, left_shoulder, right_shoulder, left_foot, right_foot, left_thigh, right_thigh, left_shin, right_shin. height goes from 0 to 1 up the part. span 0 goes around the part, and more goes up along it, which a lacing needs. Over a shoulder, span is how far down both ends reach. sweep 360 closes, and fewer degrees leave a strap open around turn. A corset has panels, and dip is how far its lower edge comes to a point in front. The width of a corset or a sole is its height. turn is where it closes, in degrees from the front toward the left. Sizes are in meters. fittings are {kind, place, size, count, spacing}, with place from 0 to 1 along the strap and kind buckle, loop, rivet, ring, pouch, vial, key, watch, tail. Colors look like #6b4a2f. Each hanging piece turns on a bone of its own, named under hooks.
    mp_character_strap_result character_strap(mp_character_strap_fields fields) const { auto result = mp_cmd_character_strap(raw, fields); check(raw); return result; }
    /// Gives an armature of a person ready moves, worked out for its own legs: idle, walk, run, jump, attack, frontFlip, backFlip, sideFlip, wave, nod, shakeHead, point, cheer, sitDown, talk, dance, swordReady, swordSlash, twoHandReady, twoHandChop, bowReady, bowShot, staffReady, staffStrike, shoulderCarry, carryWalk, rifleReady, rifleAim, rifleFire, rifleReload, rifleRun, pistolReady, pistolAim, pistolFire, pistolReload, pistolRun. Leave moves out for the first five. The clip of sitDown stays seated, and its seat is how high a chair has to be and how far behind, in meters. Weapon moves also return the grip: where a handle goes in the right hand. Gun moves return gunGrip: how the gun lies in the hand and where its parts are, in meters.
    mp_character_moves_result character_moves(mp_character_moves_fields fields) const { auto result = mp_cmd_character_moves(raw, fields); check(raw); return result; }
    /// Makes a rifle or a pistol that fits a character, puts it in its right hand and writes its moves: ready, aim, fire, reload and run. The bolt or slide and the magazine move in the clips. Give three new IDs: for the gun, its bolt or slide, and its magazine. A gun of this kind in the hand is used again, and a gun of the other kind is hidden.
    mp_character_gun_result character_gun(mp_character_gun_fields fields) const { auto result = mp_cmd_character_gun(raw, fields); check(raw); return result; }
    /// Adds a four-legged animal with bones, weights, colors and moves. The dog, the horse and the deer are one body with other numbers, so set some to get another animal. Lengths are shares of the shoulder height, and angles are in degrees. Colors are linear.
    mp_animal_add_result animal_add(mp_animal_add_fields fields) const { auto result = mp_cmd_animal_add(raw, fields); check(raw); return result; }
    /// Changes the shape, size or colors of an animal from animal.add. What you leave out stays. Naming an animal starts from its usual numbers. The place, the bones, the materials and the clips stay, and its moves are made again for the new legs.
    mp_animal_shape_result animal_shape(mp_animal_shape_fields fields) const { auto result = mp_cmd_animal_shape(raw, fields); check(raw); return result; }
    /// Gives an animal from animal.add its moves, worked out for its own legs: idle, walk, trot, run, turnLeft, turnRight. Leave moves out for all of them.
    mp_animal_moves_result animal_moves(mp_animal_moves_fields fields) const { auto result = mp_cmd_animal_moves(raw, fields); check(raw); return result; }
    /// Tells how fast a game has to move the character in each clip, and finds sliding feet, loops that jump, flights that fall too fast or too slowly, and gaps at joints.
    mp_motion_check_result motion_check(mp_motion_check_fields fields) const { auto result = mp_cmd_motion_check(raw, fields); check(raw); return result; }
    /// Brings a clip of one armature to another with other proportions, bone names or rest pose. Planted feet stay planted. Bones are matched on their own. Correct them with bones and sourceBones, one for one.
    mp_motion_transfer_result motion_transfer(mp_motion_transfer_fields fields) const { auto result = mp_cmd_motion_transfer(raw, fields); check(raw); return result; }
    /// Moves keys in time by frames, and in value by an amount. Rotation counts in degrees. Choose keys by owner, curve, ID or frames, or leave all of these out for the whole clip.
    void key_move(mp_key_move_fields fields) const { mp_cmd_key_move(raw, fields); check(raw); }
    /// Stretches the time between keys about a frame that stays in place. A factor of 2 is half the speed.
    void key_scale(mp_key_scale_fields fields) const { mp_cmd_key_scale(raw, fields); check(raw); }
    /// Turns the curve handle on one side of one key. The slope is units a second, and the weight is the share of the segment it spans.
    void key_handle(mp_key_handle_fields fields) const { mp_cmd_key_handle(raw, fields); check(raw); }
    /// Deletes keys. Choose them by owner, curve, ID or frames.
    void key_remove(mp_key_remove_fields fields) const { mp_cmd_key_remove(raw, fields); check(raw); }
    /// Sets, copies, cuts or duplicates keys, eases them, or changes what a curve does between and outside its keys. insert puts a key at frame on one curve, or on a channel of its owner: position, rotation, scale or a single value such as lightIntensity.
    mp_curve_edit_result curve_edit(mp_curve_edit_fields fields) const { auto result = mp_cmd_curve_edit(raw, fields); check(raw); return result; }
    /// Adds, changes or removes a timeline marker. From a marker with a camera on, the shot uses that camera.
    void marker_edit(mp_marker_edit_fields fields) const { mp_cmd_marker_edit(raw, fields); check(raw); }
    /// Renames a clip or changes its first and last frame. A loop key right after the end moves along.
    void clip_set(mp_clip_set_fields fields) const { mp_cmd_clip_set(raw, fields); check(raw); }
    /// Lists the steps that finish renders: color, glow, masks and blending. Each node comes with its settings and place.
    mp_composite_get_result composite_get() const { auto result = mp_cmd_composite_get(raw); check(raw); return result; }
    /// Replaces the compositing with a ready look and uses it in renders, unless that was switched off. Object in Color keeps the color of the given objects. Looks with distance start that many meters from the camera, or 5.
    void composite_look(mp_composite_look_fields fields) const { mp_cmd_composite_look(raw, fields); check(raw); }
    /// Adds a step where it has an effect right away: after one node, or before the finished picture. With fromID only that node is connected to it. compositeOperations lists the operations and their settings.
    mp_composite_add_result composite_add(mp_composite_add_fields fields) const { auto result = mp_cmd_composite_add(raw, fields); check(raw); return result; }
    /// Changes a step. Settings that are left out stay as they are. objectIDs and materialIDs choose what a mask covers.
    void composite_set(mp_composite_set_fields fields) const { mp_cmd_composite_set(raw, fields); check(raw); }
    /// Chooses what a source or mask reads: an image of the project, or a render by another camera, scene or view layer. Without any, the shot.
    void composite_source(mp_composite_source_fields fields) const { mp_cmd_composite_source(raw, fields); check(raw); }
    /// Connects, copies, mutes or removes steps, chooses the finished picture, or decides whether renders use the compositing. colorsLikeScene gives the picture the exposure and tone mapping of the scene, colorsAsInFile leaves the colors of images as they are. connect goes from fromID to nodeID, and disconnect without input frees every input.
    void composite_edit(mp_composite_edit_fields fields) const { mp_cmd_composite_edit(raw, fields); check(raw); }
    /// Lists the materials in the project, one page at a time.
    mp_materials_list_result materials_list(mp_materials_list_fields fields) const { auto result = mp_cmd_materials_list(raw, fields); check(raw); return result; }
    /// Lists the images in the project, one page at a time.
    mp_images_list_result images_list(mp_images_list_fields fields) const { auto result = mp_cmd_images_list(raw, fields); check(raw); return result; }
    /// Lists the material in each slot of an object. An empty slot is null.
    mp_material_slots_result material_slots(mp_material_slots_fields fields) const { auto result = mp_cmd_material_slots(raw, fields); check(raw); return result; }
    /// Adds a material.
    mp_material_add_result material_add(mp_material_add_fields fields) const { auto result = mp_cmd_material_add(raw, fields); check(raw); return result; }
    /// Renames a material or changes its settings. materials.list shows the IDs.
    void material_set(mp_material_set_fields fields) const { mp_cmd_material_set(raw, fields); check(raw); }
    /// Makes a copy of a material.
    mp_material_copy_result material_copy(mp_material_copy_fields fields) const { auto result = mp_cmd_material_copy(raw, fields); check(raw); return result; }
    /// Deletes a material that no object uses.
    void material_remove(mp_material_remove_fields fields) const { mp_cmd_material_remove(raw, fields); check(raw); }
    /// Deletes every material that no object uses.
    mp_materials_remove_unused_result materials_remove_unused() const { auto result = mp_cmd_materials_remove_unused(raw); check(raw); return result; }
    /// Puts a material on an object.
    void material_assign(mp_material_assign_fields fields) const { mp_cmd_material_assign(raw, fields); check(raw); }
    /// Empties a material slot of an object.
    void material_unassign(mp_material_unassign_fields fields) const { mp_cmd_material_unassign(raw, fields); check(raw); }
    /// Uses an image that is already in the project as a texture.
    void material_texture(mp_material_texture_fields fields) const { mp_cmd_material_texture(raw, fields); check(raw); }
    /// Removes a texture from a material.
    void material_clear_texture(mp_material_clear_texture_fields fields) const { mp_cmd_material_clear_texture(raw, fields); check(raw); }
    /// Reads the palette of the project: its colors, its looks and what follows them.
    mp_palette_get_result palette_get() const { auto result = mp_cmd_palette_get(raw); check(raw); return result; }
    /// Changes the palette of the project, and everything that follows it, in one step. look chooses the look that shows. swatches are {name, color, roughness, metallic, looks: [{look, color}], rename, remove}, with colors such as #6b4a2f. looks are {name, like, rename, remove}. links are {material, color}, by name. fills are {object, color, faces}. collect gathers the colors that the project has. remove takes the palette away.
    mp_palette_edit_result palette_edit(mp_palette_edit_fields fields) const { auto result = mp_cmd_palette_edit(raw, fields); check(raw); return result; }
    /// Gives several textured objects one material with one shared set of images and a new UV map, looking the same as before. Materials that cannot be one, such as with another clear coat, get a set of their own, also when they are on one object.
    mp_textures_combine_result textures_combine(mp_textures_combine_fields fields) const { auto result = mp_cmd_textures_combine(raw, fields); check(raw); return result; }
    /// Draws what detailed objects show into one set of images for their low-poly copies. Low-poly materials that cannot be one, such as glass and metal, get a set each. Each pair is {low: id, high: [ids]}.
    mp_textures_bake_result textures_bake(mp_textures_bake_fields fields) const { auto result = mp_cmd_textures_bake(raw, fields); check(raw); return result; }
    /// Traces the light and shadow that fall on objects and draws them into one image with a second UV map, as games want it. The colors stay as they are.
    mp_textures_bake_light_result textures_bake_light(mp_textures_bake_light_fields fields) const { auto result = mp_cmd_textures_bake_light(raw, fields); check(raw); return result; }
    /// Traces the light and shadow that fall on objects and keeps them in the points of their meshes, without an image or a second UV map. Shadows are only as fine as the points. The settings are samples and bounces.
    mp_textures_bake_point_light_result textures_bake_point_light(mp_textures_bake_point_light_fields fields) const { auto result = mp_cmd_textures_bake_point_light(raw, fields); check(raw); return result; }
    /// Takes baked light away again, from images with their UV map and from points.
    void textures_remove_light(mp_textures_remove_light_fields fields) const { mp_cmd_textures_remove_light(raw, fields); check(raw); }
    /// Lists the modifiers of an object, first to last.
    mp_modifiers_list_result modifiers_list(mp_modifiers_list_fields fields) const { auto result = mp_cmd_modifiers_list(raw, fields); check(raw); return result; }
    /// Adds a modifier to an object.
    mp_modifier_add_result modifier_add(mp_modifier_add_fields fields) const { auto result = mp_cmd_modifier_add(raw, fields); check(raw); return result; }
    /// Changes a modifier. Settings that are left out stay as they are.
    void modifier_set(mp_modifier_set_fields fields) const { mp_cmd_modifier_set(raw, fields); check(raw); }
    /// Moves a modifier to another place in the list.
    void modifier_move(mp_modifier_move_fields fields) const { mp_cmd_modifier_move(raw, fields); check(raw); }
    /// Removes a modifier.
    void modifier_remove(mp_modifier_remove_fields fields) const { mp_cmd_modifier_remove(raw, fields); check(raw); }
    /// Makes a modifier, and those above it, part of the mesh.
    mp_modifier_apply_result modifier_apply(mp_modifier_apply_fields fields) const { auto result = mp_cmd_modifier_apply(raw, fields); check(raw); return result; }
    /// Lists the geometry nodes of an object.
    mp_graph_get_result graph_get(mp_graph_get_fields fields) const { auto result = mp_cmd_graph_get(raw, fields); check(raw); return result; }
    /// Turns one geometry node off or on.
    void graph_mute(mp_graph_mute_fields fields) const { mp_cmd_graph_mute(raw, fields); check(raw); }
    /// Removes the geometry nodes of an object.
    void graph_clear(mp_graph_clear_fields fields) const { mp_cmd_graph_clear(raw, fields); check(raw); }
};

/// A live change to an object's shape.
struct Modifier {
    mp_modifier raw;
    std::string id() const { return raw.id; }
    void rename(const std::string &name) const { mp_rename_modifier(raw, name.c_str()); check(raw.object.scene); }
    /// Turns it on or off.
    void enable(bool enabled = true) const { mp_enable_modifier(raw, enabled); check(raw.object.scene); }
    /// Moves it to another place in the list, from 0.
    void move(int index) const { mp_move_modifier(raw, index); check(raw.object.scene); }
    /// Makes it, and those above it, part of the mesh.
    void apply() const { mp_apply_modifier(raw); check(raw.object.scene); }
    void remove() const { mp_remove_modifier(raw); check(raw.object.scene); }
};

// Mesh operations and modifiers.
class Shape {
public:
    mp_object raw;

    /// Rounds or cuts off edges.
    void bevel(mp_parts parts, mp_bevel_settings settings) const { mp_bevel(raw, parts, settings); check(raw.scene); }
    /// Joins two open borders with new faces.
    void bridge(mp_parts parts, mp_bridge_settings settings = {}) const { mp_bridge(raw, parts, settings); check(raw.scene); }
    /// Removes seam marks.
    void clear_seam(mp_parts parts) const { mp_clear_seam(raw, parts); check(raw.scene); }
    /// Removes sharp marks.
    void clear_sharp(mp_parts parts) const { mp_clear_sharp(raw, parts); check(raw.scene); }
    /// Cuts along points on the surface.
    void cut(mp_cut_settings settings) const { mp_cut(raw, settings); check(raw.scene); }
    /// Deletes parts of the mesh.
    void delete_(mp_parts parts) const { mp_delete(raw, parts); check(raw.scene); }
    /// Removes edges and joins the faces beside them.
    void dissolve(mp_parts parts) const { mp_dissolve(raw, parts); check(raw.scene); }
    /// Removes points and joins the faces around them.
    void dissolve_vertices(mp_parts parts) const { mp_dissolve_vertices(raw, parts); check(raw.scene); }
    /// Pulls faces out or pushes them in.
    void extrude(mp_parts parts, mp_extrude_settings settings) const { mp_extrude(raw, parts, settings); check(raw.scene); }
    /// Closes an open border with a face.
    void fill(mp_parts parts) const { mp_fill(raw, parts); check(raw.scene); }
    /// Turns faces inside out.
    void flip_normals(mp_parts parts) const { mp_flip_normals(raw, parts); check(raw.scene); }
    /// Fills one even boundary loop with quads. Span sets the columns (0 fits automatically). Offset turns the grid by edges. Set simple to false for Smooth Boundary Blend.
    void grid_fill(mp_parts parts, mp_grid_fill_settings settings = {}) const { mp_grid_fill(raw, parts, settings); check(raw.scene); }
    /// Makes smaller faces inside faces. Faces that lie in one plane share a border, or each gets its own with individual.
    void inset(mp_parts parts, mp_inset_settings settings) const { mp_inset(raw, parts, settings); check(raw.scene); }
    /// Adds rings of edges across a strip of faces.
    void loop_cut(mp_parts parts, mp_loop_cut_settings settings = {}) const { mp_loop_cut(raw, parts, settings); check(raw.scene); }
    /// Marks edges as seams for unwrapping.
    void mark_seam(mp_parts parts) const { mp_mark_seam(raw, parts); check(raw.scene); }
    /// Marks edges as sharp.
    void mark_sharp(mp_parts parts) const { mp_mark_sharp(raw, parts); check(raw.scene); }
    /// Merges points into one.
    void merge(mp_parts parts) const { mp_merge(raw, parts); check(raw.scene); }
    /// Splits faces into triangles around their centers.
    void poke(mp_parts parts, mp_poke_settings settings = {}) const { mp_poke(raw, parts, settings); check(raw.scene); }
    /// Points all faces outward.
    void recalculate_normals(mp_parts parts) const { mp_recalculate_normals(raw, parts); check(raw.scene); }
    /// Turns part of a mesh, in scene space.
    void rotate(mp_parts parts, mp_rotate_settings settings) const { mp_rotate(raw, parts, settings); check(raw.scene); }
    /// Scales part of a mesh, in scene space.
    void scale(mp_parts parts, mp_scale_settings settings) const { mp_scale(raw, parts, settings); check(raw.scene); }
    /// Shows faces flat.
    void shade_flat(mp_parts parts) const { mp_shade_flat(raw, parts); check(raw.scene); }
    /// Shows faces smooth.
    void shade_smooth(mp_parts parts) const { mp_shade_smooth(raw, parts); check(raw.scene); }
    /// Moves points along their normals.
    void shrink_fatten(mp_parts parts, mp_shrink_fatten_settings settings) const { mp_shrink_fatten(raw, parts, settings); check(raw.scene); }
    /// Evens out points.
    void smooth(mp_parts parts, mp_smooth_settings settings = {}) const { mp_smooth(raw, parts, settings); check(raw.scene); }
    /// Moves points toward a sphere.
    void sphere(mp_parts parts, mp_sphere_settings settings = {}) const { mp_sphere(raw, parts, settings); check(raw.scene); }
    /// Sweeps faces around an axis.
    void spin(mp_parts parts, mp_spin_settings settings = {}) const { mp_spin(raw, parts, settings); check(raw.scene); }
    /// Separates the faces along edges.
    void split(mp_parts parts) const { mp_split(raw, parts); check(raw.scene); }
    /// Divides faces into smaller ones.
    void subdivide(mp_parts parts, mp_subdivide_settings settings = {}) const { mp_subdivide(raw, parts, settings); check(raw.scene); }
    /// Moves part of a mesh, in scene space.
    void translate(mp_parts parts, mp_translate_settings settings) const { mp_translate(raw, parts, settings); check(raw.scene); }
    /// Splits faces into triangles.
    void triangulate(mp_parts parts) const { mp_triangulate(raw, parts); check(raw.scene); }
    /// Projects texture coordinates onto faces.
    void uv_project(mp_parts parts, mp_uv_project_settings settings = {}) const { mp_uv_project(raw, parts, settings); check(raw.scene); }
    /// Unwraps texture coordinates.
    void uv_unwrap(mp_uv_unwrap_settings settings = {}) const { mp_uv_unwrap(raw, settings); check(raw.scene); }
    /// Merges points that are close together.
    void weld(mp_parts parts, mp_weld_settings settings = {}) const { mp_weld(raw, parts, settings); check(raw.scene); }
    /// Cut the points off, or round them.
    void bevel_vertices(mp_parts parts, mp_bevel_vertices_settings settings = {}) const { mp_bevel_vertices(raw, parts, settings); check(raw.scene); }
    /// Tear the surface open along the edges, or at the points.
    void rip(mp_parts parts, mp_rip_settings settings = {}) const { mp_rip(raw, parts, settings); check(raw.scene); }
    /// Shrink each connected group of edges or faces to one point.
    void collapse(mp_parts parts) const { mp_collapse(raw, parts); check(raw.scene); }
    /// Remove edge loops and join the faces on both sides.
    void delete_loop(mp_parts parts, mp_delete_loop_settings settings = {}) const { mp_delete_loop(raw, parts, settings); check(raw.scene); }
    /// Remove edges and points where the surface is nearly flat.
    void dissolve_flat(mp_parts parts, mp_dissolve_flat_settings settings = {}) const { mp_dissolve_flat(raw, parts, settings); check(raw.scene); }
    /// Pair adjoining triangles into quads.
    void triangles_to_quads(mp_parts parts, mp_triangles_to_quads_settings settings = {}) const { mp_triangles_to_quads(raw, parts, settings); check(raw.scene); }
    /// Undo even subdivision to get a coarser mesh.
    void reduce_subdivision(mp_parts parts, mp_reduce_subdivision_settings settings = {}) const { mp_reduce_subdivision(raw, parts, settings); check(raw.scene); }
    /// Move the selection the same distance away from its center, or toward it.
    void push_pull(mp_parts parts, mp_push_pull_settings settings = {}) const { mp_push_pull(raw, parts, settings); check(raw.scene); }
    /// Slant the selection along one axis.
    void shear(mp_parts parts, mp_shear_settings settings = {}) const { mp_shear(raw, parts, settings); check(raw.scene); }
    /// Add an edge loop on both sides of the edges.
    void offset_edge_loops(mp_parts parts, mp_offset_edge_loops_settings settings = {}) const { mp_offset_edge_loops(raw, parts, settings); check(raw.scene); }
    /// Turn the faces into a panel with thickness.
    void solidify_faces(mp_parts parts, mp_solidify_faces_settings settings = {}) const { mp_solidify_faces(raw, parts, settings); check(raw.scene); }
    /// Turn the faces into bars along their edges.
    void wireframe_faces(mp_parts parts, mp_wireframe_faces_settings settings = {}) const { mp_wireframe_faces(raw, parts, settings); check(raw.scene); }
    /// Cut the faces where they cross the rest of the mesh, or join the two.
    void intersect(mp_parts parts, mp_intersect_settings settings = {}) const { mp_intersect(raw, parts, settings); check(raw.scene); }

    /// Repeats the object.
    Modifier add_array(mp_array_modifier settings = {}) const { Modifier made{mp_add_array(raw, settings)}; check(raw.scene); return made; }
    /// Rounds edges or corners.
    Modifier add_bevel(mp_bevel_modifier settings = {}) const { Modifier made{mp_add_bevel(raw, settings)}; check(raw.scene); return made; }
    /// Builds a round body around the edges.
    Modifier add_body(mp_body_modifier settings = {}) const { Modifier made{mp_add_body(raw, settings)}; check(raw.scene); return made; }
    /// Adds, cuts out or keeps the overlap with another object.
    Modifier add_boolean(mp_boolean_modifier settings) const { Modifier made{mp_add_boolean(raw, settings)}; check(raw.scene); return made; }
    /// Lets the faces appear one after another.
    Modifier add_build(mp_build_modifier settings = {}) const { Modifier made{mp_add_build(raw, settings)}; check(raw.scene); return made; }
    /// Bends the object along a curve.
    Modifier add_curve(mp_curve_modifier settings) const { Modifier made{mp_add_curve(raw, settings)}; check(raw.scene); return made; }
    /// Repeats the object along a curve.
    Modifier add_curve_array(mp_curve_array_modifier settings) const { Modifier made{mp_add_curve_array(raw, settings)}; check(raw.scene); return made; }
    /// Reduces the number of faces.
    Modifier add_decimate(mp_decimate_modifier settings = {}) const { Modifier made{mp_add_decimate(raw, settings)}; check(raw.scene); return made; }
    /// Roughens the surface with noise.
    Modifier add_displace(mp_displace_modifier settings = {}) const { Modifier made{mp_add_displace(raw, settings)}; check(raw.scene); return made; }
    /// Moves with another object, such as clothing with a body.
    Modifier add_follow(mp_follow_modifier settings = {}) const { Modifier made{mp_add_follow(raw, settings)}; check(raw.scene); return made; }
    /// Leaves out part of the mesh.
    Modifier add_hide() const { Modifier made{mp_add_hide(raw)}; check(raw.scene); return made; }
    /// Mirrors the object.
    Modifier add_mirror(mp_mirror_modifier settings = {}) const { Modifier made{mp_add_mirror(raw, settings)}; check(raw.scene); return made; }
    /// Places pictures on the object as a projector would.
    Modifier add_project(mp_project_modifier settings = {}) const { Modifier made{mp_add_project(raw, settings)}; check(raw.scene); return made; }
    /// Raises the surface by the brightness of a picture.
    Modifier add_relief(mp_relief_modifier settings = {}) const { Modifier made{mp_add_relief(raw, settings)}; check(raw.scene); return made; }
    /// Rebuilds the surface with even faces.
    Modifier add_remesh(mp_remesh_modifier settings = {}) const { Modifier made{mp_add_remesh(raw, settings)}; check(raw.scene); return made; }
    /// Sweeps the object around an axis.
    Modifier add_screw(mp_screw_modifier settings = {}) const { Modifier made{mp_add_screw(raw, settings)}; check(raw.scene); return made; }
    /// Pulls the object onto another surface.
    Modifier add_shrinkwrap(mp_shrinkwrap_modifier settings) const { Modifier made{mp_add_shrinkwrap(raw, settings)}; check(raw.scene); return made; }
    /// Twists, bends or tapers the object.
    Modifier add_simple_deform(mp_simple_deform_modifier settings = {}) const { Modifier made{mp_add_simple_deform(raw, settings)}; check(raw.scene); return made; }
    /// Evens out the surface.
    Modifier add_smooth(mp_smooth_modifier settings = {}) const { Modifier made{mp_add_smooth(raw, settings)}; check(raw.scene); return made; }
    /// Gives thin surfaces a thickness.
    Modifier add_solidify(mp_solidify_modifier settings = {}) const { Modifier made{mp_add_solidify(raw, settings)}; check(raw.scene); return made; }
    /// Bends the object between two others, like a cable.
    Modifier add_span(mp_span_modifier settings = {}) const { Modifier made{mp_add_span(raw, settings)}; check(raw.scene); return made; }
    /// Makes the surface smooth and round.
    Modifier add_subdivide(mp_subdivide_modifier settings = {}) const { Modifier made{mp_add_subdivide(raw, settings)}; check(raw.scene); return made; }
    /// Copies surface data from another object.
    Modifier add_transfer(mp_transfer_modifier settings) const { Modifier made{mp_add_transfer(raw, settings)}; check(raw.scene); return made; }
    /// Splits faces into triangles.
    Modifier add_triangulate() const { Modifier made{mp_add_triangulate(raw)}; check(raw.scene); return made; }
    /// Makes waves or ripples that move with time.
    Modifier add_waves(mp_waves_modifier settings = {}) const { Modifier made{mp_add_waves(raw, settings)}; check(raw.scene); return made; }
    /// Improves shading on large flat faces.
    Modifier add_weighted_normal(mp_weighted_normal_modifier settings = {}) const { Modifier made{mp_add_weighted_normal(raw, settings)}; check(raw.scene); return made; }
    /// Merges points that are close together.
    Modifier add_weld(mp_weld_modifier settings = {}) const { Modifier made{mp_add_weld(raw, settings)}; check(raw.scene); return made; }
    /// Turns edges into thin bars.
    Modifier add_wireframe(mp_wireframe_modifier settings = {}) const { Modifier made{mp_add_wireframe(raw, settings)}; check(raw.scene); return made; }
};
