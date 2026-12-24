use macpoly::*;

fn main() {
    run("Light and sculpt", &[Permission::EditDocument, Permission::RunTools], |scene| {
        let (tools, ball) = (scene.tools(), scene.add("Clay ball", "sphere")?);
        let light = tools.object_add_light(ObjectAddLightTool {
            kind: Some("area"),
            name: Some("Window"),
            position: Some([2.0, 3.0, 2.0]),
            width: Some(2.0),
            ..Default::default()
        })?;
        let path = [[0.0, 0.0, 0.5], [0.15, 0.0, 0.45]];
        tools.mesh_sculpt_stroke(MeshSculptStrokeTool { object: &ball.id, brush: "draw", points: &path, radius: Some(0.2), strength: Some(0.8), ..Default::default() })?;
        tools.object_physics(ObjectPhysicsTool { action: "apply", objects: Some(&[&ball.id]), kind: Some("rigid"), mass: Some(2.0), ..Default::default() })?;
        println!("light {} selected", light.selection.len());
        Ok(())
    })
}
