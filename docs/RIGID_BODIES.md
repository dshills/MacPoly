# Rigid bodies and joints

How things that fall, stack, hang and hinge behave when you simulate a scene. Distances are metres, masses kilograms and forces newtons.

## Bodies

- **Friction** of a pair is the geometric mean of both values. Two surfaces of 0.5 hold a box on a slope of up to 26 degrees.
- **Bounce** of a pair is the larger of the two values. Impacts slower than 0.5 m/s never bounce, so that things come to rest.
- **Damping** is the share of speed lost each second, measured against the air. With wind, damped bodies drift along with it.
- **Resting groups fall asleep** after half a second and wake together when something touches them or their support moves. A body that starts asleep stays where it is, even in mid air, until something touches it or a [force field](FORCES_AND_SHATTERING.md) is strong enough to move it.
- **Obstacles** push and carry bodies: a moving belt takes boxes along, a turntable turns them. Nothing pushes an obstacle back.
- **A release frame** lets a body follow its keys and then fly on with the speed it has at that moment.
- **Fast bodies** stop at thin walls, whatever their speed. Overlapping bodies move apart gently when the run starts, so place them clear of each other where you can.
- **Quality:** more steps make fast contact and long chains more exact. More iterations make tall stacks and heavy loads on light parts firmer.

## Joints

Positive speeds, angles and distances describe the first object as seen from the second object, or from the world.

| Joint | What it leaves free | Limits | Motor |
| --- | --- | --- | --- |
| Fixed | Nothing | | |
| Hinge | Turning about the joint axis | Angle, up to half a turn each way | Speed and greatest torque |
| Ball | Turning every way | Cone around the joint axis | |
| Slider | Moving along the joint axis | Distance | Speed and greatest force |
| Spring | Everything. Pulls back to the starting length | | |
| Distance | Everything but the length | Shortest and longest length | |

- A **distance** joint without limits is a stiff rod of the starting length. For a rope, set the shortest length to 0 and the longest to the length of the rope.
- A **spring** or **distance** joint works between its two ends. If both ends start at one place, a spring pulls back to that place.
- A joint **breaks** when the pull on it, averaged over one step, passes the breaking force. Twisting alone does not break it. It stays broken for the rest of the run.
- Joined objects pass through each other unless **collide** is on. After their joint breaks they collide again, as soon as they are clear of each other.
