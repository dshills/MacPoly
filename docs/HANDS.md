# Hands

Characters with medium detail or more have full hands: separate fingers with three joints each, knuckles and nails. Low-poly characters keep a simple hand, where all fingers move together, because games count bones.

## Pose the hands

Select the character and open **Hands** in the inspector. Choose the left hand, the right hand or both, then a pose: Flat, Relaxed, Open, Fist, Pointing, On the Hip, Holding or Fingertips.

| Slider | What it does |
| --- | --- |
| Curl | Opens or closes the fingers |
| Spread | Presses the fingers together or fans them out |
| Thumb | Moves the thumb out to the side, or in over the palm |

**Blend Toward** mixes in a second pose.

**On the Hip** moves the arm as well. The palm lies on the side of the waist, on the body or on the clothes there, the wrist bends, the elbow points out, and each finger closes until it touches. In an animation the hand stays on the hip while the body moves: choose the animation first. Switch off **Bring the Palm to It** to change only the fingers. A wide skirt or a cape gives way to the hand.

The pose holds in the still figure and in every animation that moves these fingers. Scripts and agents can also set a key at one frame, to open or close a hand over time.

## Hold something

1. Put the object in the hand. Agents use `object_attach_to_bone` with `place` `hand`.
2. Choose the object under **Close Around** and click **Close**. The object slides into the palm of the hand that carries it and keeps its direction: the hand turns to it, in the still pose and in every animation. If it lies far across the hand, more than 50 degrees, the object turns instead, and MacPoly says by how much. A second hand moves to it with its arm. Switch off **Bring the Palm to It** to move only the fingers.

Each finger bends until it touches the surface, and the thumb closes over it. Fingers stay on the object while it moves. For something held in both hands, choose **Both**. Gloves count as part of the finger.

If a hand is too far from the object, MacPoly says so and changes nothing.

### Thin things

A hand takes what is thinner than about a centimeter between the tips of thumb and index finger, from both sides, and the other fingers stay loose: a card, a letter, a flower, a needle or a key. The thing goes to the fingertips and points out of the hand. **Hold With** changes this:

| Choice | What it does |
| --- | --- |
| By Itself | Fingertips for thin things, the whole hand for all others |
| Whole Hand | All fingers close around it |
| Fingertips | Thumb and index finger, also for something thicker, such as a cup by its handle |
| Between Two Fingers | Index and middle finger |

Curl and Spread then move only the free fingers. Agents and scripts use `grasp`.

## The wrist

A full hand comes with a bone called Forearm Twist in each arm. It takes half of the hand's roll into the forearm, so the wrist stays full when the hand turns. It follows by itself and needs no keys.

## Shape the hands

Agents and scripts set these when they add a character. 1 is an ordinary hand.

| Setting | From | To |
| --- | --- | --- |
| Size | 0.6 | 1.6 |
| Finger length | 0.7 | 1.4 |
| Finger thickness | 0.7 | 1.4 |
| Knuckles | 0 | 2 |
| Nail length | 0, without nails | 3 |

Choose simple hands to save 28 bones, for example for a crowd in a game.

## Existing characters

Characters in saved projects keep the hands they have. The bones for the hand and for all fingers together have the same names and places as before, so animations made earlier move a new character too.
