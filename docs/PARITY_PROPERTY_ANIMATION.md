# Animated properties and drivers

Select an object and open **Object → Properties and Drivers**. The target menu lists object transforms, lights, perspective cameras, materials, shape weights, joint translations, supported modifier values, geometry inputs, shader constants and custom properties. The selected object comes first. Renaming an object leaves keyframes and driver connections intact.

## Key a property

1. Choose or create a clip in the timeline.
2. Select the target, move the playhead, enter a value and choose **Key frame**. Repeat at a second frame. Interpolation applies to the segment after each key.
3. Scrub to inspect the evaluated value. Use **Remove** to delete one key or the curve. Removing a key also removes its weighted handles.

Property curves follow the source clip's integer key ticks, strip timing, repeats, reversal, blend mode and influence. An object slot redirects channels from its source object. A slot bound to a different object skips the channel. A redirected sub-element must resolve on the new owner. Curves can carry the same weighted handles and channel modifiers as ordinary tracks through the document API.

## Drive a corrective shape

1. Choose a shape weight as the target.
2. Enter `clamp(a / (pi / 2), 0, 1)` and select a joint's **jointAngle** as input **a**.
3. Choose **Apply driver**. A 45-degree rotation from the local rest orientation produces a weight of 0.5. A 90-degree rotation gives full influence.

Joint angle is the unsigned shortest quaternion distance from the local rest rotation in radians. Drivers see blended local animation before object constraints and IK. A post-IK corrective requires a separate rig operation. For a custom scalar, enter its name and value and choose **Set value**. The same name on the same object updates that custom property.

## Expression reference

- Use decimal numbers, named inputs, parentheses, unary signs, addition, subtraction, multiplication and division. Scientific notation is accepted.
- Supported functions are `abs(x)`, `sin(x)`, `cos(x)`, `sqrt(x)`, `min(a,b)`, `max(a,b)` and `clamp(x,low,high)`.
- `time` is absolute scene time in seconds. `tick` is the absolute scene tick expressed as a double. `pi` is the circular constant. These names are reserved.
- Inputs use ASCII letters, digits and underscores, beginning with a letter or underscore. The parser permits 512 ASCII characters, 128 operands or nested expression entries, 24 levels of nesting and 16 bound inputs per driver.
- The evaluator first blends ordinary animation and scalar curves, then runs one driver per target in dependency order. A driver overrides any curve on its target. Cycles, missing targets, arithmetic errors and invalid output ranges identify the source path. Failed driver evaluation discards partial property writes and blocks dependent output.

## Scope

The current channels cover local position and scale components, joint translation, read-only joint angle, perspective focal length, light intensity and RGB, base color, opacity, emission, metallic, roughness, shape weight, bevel width, solidify thickness, simple deform factor, float geometry parameters, unbaked typed shader float constants and custom scalar values. Animated material factors are subject to the active shader graph. Drive an exposed constant when the graph supplies that value. Remove dependent drivers or curves before deleting their source entities.

Run the native test classes `DriverExpressionTests`, `PropertyDriverTests` and `PropertyAnimationStorageTests` for the grammar, scene evaluation and package checks. The Q20 test samples rational-rate timing, reversed and additive strips, lighting, material response and a corrective vertex on the same scene.
