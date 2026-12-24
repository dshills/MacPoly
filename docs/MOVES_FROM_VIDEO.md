# Moves from a video: a short plan

Goal: "make my hero move like the person in this clip", in one call, on any figure. Nothing here is built yet.

## What goes in
1. **A video file** (`path`, optional start and end second). The Mac finds the body itself with Apple's Vision framework, on the device.
   Its 3D body request gives 17 joints and exists since macOS 14; MacPoly needs macOS 15 anyway.
2. **Joint positions**, for an agent that has its own tracker: a rate, joint names, and one point in meters for each joint and frame. A joint may be missing in a frame.

Single pictures need nothing new: an agent can look at a picture and pose the figure with `rig_animate`.

## How it meets Bring a Move
Both inputs become the same thing, a `SkeletonMotion`, which Bring a Move already carries to any figure. New is only the way there:
- one stick figure with fixed bone lengths, the median over all frames;
- gaps filled when short, and reported when long;
- shaking taken out without making fast blows soft;
- the floor found from the feet, and feet held where they stand;
- turns of each bone worked out from the points. Points say nothing about how a forearm or the head is rolled, so those stay at rest.

Then the usual path: transfer, `motion_check`, and a reply that names weak stretches by second.

## What it will not do at first
Fingers, faces, a moving camera, and two people at once. With several people in view, it follows the largest one and says so.

## First step, before any tool
Measure whether Vision is good enough. MacPoly draws its own hero walking, running and striking, and Vision reads those pictures.
The true joints are known, so the error is a number in centimeters. This also avoids using anybody's video for tests.
- Good enough: the walk is recognized as a walk by `motion_check`, and joints are within about 5 cm on a figure of 1.8 m.
- If not: ship only input 2, and look for a better tracker separately.

Drawn figures may be harder for Vision than filmed people, so a bad result needs a second look with a filmed clip that Davin provides.

## Open for Davin
Whose moves may be copied is up to the person who brings the video. The tool should say so in one line.
