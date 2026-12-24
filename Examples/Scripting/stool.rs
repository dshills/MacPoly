//! Builds a stool. Give a number of legs to get something other than three.
use macpoly::*;
use std::f64::consts::PI;

const FRONT: f64 = 2.0; // meters from the middle of the scene, toward you

fn main() {
    let legs = std::env::args().nth(1).and_then(|text| text.parse().ok()).unwrap_or(3);
    let needs = [
        Permission::EditDocument,
        Permission::ReadMesh,
        Permission::EditMesh,
        Permission::EditMaterial,
        Permission::EditModifier,
    ];
    run("Make a stool", &needs, |scene| stool(scene, legs));
}

fn stool(scene: &Scene, legs: usize) -> Result<()> {
    let oak = scene.add_material(
        "Oak",
        MaterialSettings {
            base_color: Some([0.62, 0.42, 0.24, 1.0]),
            roughness: Some(0.55),
            surface_pattern: Some("woodGrain"),
            ..Default::default()
        },
    )?;

    let seat = scene.add_sized("Seat", "cylinder", [0.36, 0.04, 0.36])?;
    seat.place(Place { position: Some([0.0, 0.46, FRONT]), ..Default::default() })?;
    let (points, faces) = seat.read_mesh()?;
    seat.edit(Parts::Faces(&[highest(&points, &faces)]), &Inset { thickness: 0.027, ..Default::default() })?;
    seat.edit(Parts::LastResult, &Extrude { distance: -0.008, ..Default::default() })?;
    seat.add_modifier(&BevelModifier { width: Some(0.004), segments: Some(3), ..Default::default() })?;
    seat.set_material(&oak)?;

    let mut parts = vec![seat];
    for number in 0..legs {
        let (z, x) = (2.0 * PI * number as f64 / legs as f64).sin_cos();
        let lean = 8f64.to_radians() / 2.0;
        let leg = scene.add_sized(&format!("Leg {}", number + 1), "cylinder", [0.028, 0.45, 0.028])?;
        leg.place(Place {
            position: Some([0.14 * x, 0.22, FRONT + 0.14 * z]),
            rotation: Some([z * lean.sin(), 0.0, -x * lean.sin(), lean.cos()]),
            ..Default::default()
        })?;
        leg.set_material(&oak)?;
        parts.push(leg);
    }
    scene.select(&parts)?;
    println!("Made a stool with {legs} legs");
    Ok(())
}

fn highest(points: &[Vector], faces: &[Vec<usize>]) -> usize {
    let height = |face: &Vec<usize>| face.iter().map(|point| points[*point][1]).sum::<f64>() / face.len() as f64;
    (0..faces.len()).max_by(|a, b| height(&faces[*a]).total_cmp(&height(&faces[*b]))).unwrap_or(0)
}
