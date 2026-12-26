"""Estimate a standing figure from normalized top-left Vision landmarks."""


def measure(report, height):
    pose = report["joints"]
    required = ["root", "neck", "nose"] + [side + joint for side in ("left", "right")
                                          for joint in ("Shoulder", "Eye", "Knee", "Ankle", "Hip")]
    missing = [key for key in required if key not in pose or pose[key][2] < .35]
    if missing:
        raise ValueError("Choose a clearer standing reference. Uncertain joints: " + ", ".join(missing))

    def mid(joint):
        return (pose["left" + joint][1] + pose["right" + joint][1]) / 2

    eye, neck, hip, knee, ankle = mid("Eye"), pose["neck"][1], pose["root"][1], mid("Knee"), mid("Ankle")
    if not eye < neck < hip < knee < ankle or ankle - eye < .46:
        raise ValueError("Use a front view with the entire standing figure visible.")
    # Eyes and ankles are detected. Crown and soles are estimates.
    crown = max(0, eye - (neck - eye) * .55)
    sole = min(1, ankle + (ankle - knee) * .46)
    size = sole - crown
    span = abs(pose["leftShoulder"][0] - pose["rightShoulder"][0]) * report["width"] / report["height"]
    if span < .09 * size:
        raise ValueError("Turn the shoulders toward the camera.")
    head = min(.23, max(.10, 2 * (eye - crown) / size))
    legs = min(.60, .779 - head, max(.25, (sole - hip) / size))
    width = min(1.8, max(.6, span / size / .206))
    return dict(height=height, head=round(head, 4), legs=round(legs, 4), width=round(width, 4)), size, sole
