//! Scripts that change a MacPoly project. Rust 1.88 or later, no other packages.
//!
//! ```no_run
//! use macpoly::*;
//!
//! fn main() {
//!     run("Add a post", &[Permission::EditDocument, Permission::EditMesh], |scene| {
//!         let post = scene.add("Post", "cube")?;
//!         post.edit(Parts::All, &Bevel { width: 0.02, ..Default::default() })
//!     })
//! }
//! ```
//!
//! Everything happens on a copy. It becomes one undo step when the function
//! returns `Ok`. Run the program in MacPoly or with `macpoly script run`.

mod commands;
mod json;
mod tools;

pub use commands::*;
pub use tools::*;
pub use json::{Buffer, Fields, FromJson, Json, Write, Writer};
use json::{maybe, needed};

use std::cell::{Cell, RefCell};
use std::io::{BufRead, BufReader, Read, Write as _};
use std::os::unix::net::UnixStream;

/// x, y, z. Y is up and lengths are in meters.
pub type Vector = [f64; 3];
/// x, y, z, w.
pub type Quaternion = [f64; 4];
/// Red, green, blue and opacity, from 0 to 1.
pub type Color = [f64; 4];

/// A refused command, or an error of the script itself.
#[derive(Clone, Debug)]
pub struct Error {
    /// A stable name, such as "invalid_command".
    pub code: String,
    pub message: String,
    /// The place of the refused command in its batch.
    pub command: Option<usize>,
}

pub type Result<T> = std::result::Result<T, Error>;

impl Error {
    pub fn new(code: &str, message: impl Into<String>) -> Self {
        Error { code: code.into(), message: message.into(), command: None }
    }
}
impl std::fmt::Display for Error {
    fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        f.write_str(&self.message)
    }
}
impl std::error::Error for Error {}
impl From<std::io::Error> for Error {
    fn from(error: std::io::Error) -> Self {
        Error::new("cancelled", format!("MacPoly closed the connection: {error}"))
    }
}
/// Lets a script end with `Err("reason".into())`.
impl From<&str> for Error {
    fn from(message: &str) -> Self {
        Error::new("script", message)
    }
}
impl From<String> for Error {
    fn from(message: String) -> Self {
        Error::new("script", message)
    }
}

/// Makes an ID for something a script is about to create.
pub fn new_id() -> String {
    let mut b = [0u8; 16];
    std::fs::File::open("/dev/urandom").and_then(|mut file| file.read_exact(&mut b)).expect("macOS always has random numbers");
    b[6] = b[6] & 0x0f | 0x40;
    b[8] = b[8] & 0x3f | 0x80;
    let hex: String = b.iter().map(|byte| format!("{byte:02x}")).collect();
    [&hex[..8], &hex[8..12], &hex[12..16], &hex[16..20], &hex[20..]].join("-")
}

struct NoFields;
impl Fields for NoFields {
    fn write(&self, _: &mut Writer) {}
}

struct Call<'a> {
    name: &'a str,
    settings: &'a dyn Fields,
}
impl Fields for Call<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("tool", &self.name);
        out.field("settings", &self.settings);
    }
}

/// An image a tool made. `kind` is a name such as "image/png".
#[derive(Clone, Debug)]
pub struct Picture {
    pub kind: String,
    pub data: Vec<u8>,
}

/// What a tool answers.
#[derive(Clone, Debug)]
pub struct ToolReply {
    /// The tool's own result.
    pub result: Json,
    pub notes: Vec<String>,
    pub pictures: Vec<Picture>,
    /// The IDs of the selected objects.
    pub selection: Vec<String>,
}

/// The project's scene, on a copy that belongs to this script.
pub struct Scene {
    connection: RefCell<BufReader<UnixStream>>,
    count: Cell<i64>,
}

/// One command of a batch.
pub struct Step<'a> {
    pub name: &'a str,
    pub fields: &'a dyn Fields,
}

impl Scene {
    fn call(&self, method: &str, params: &str) -> Result<Json> {
        self.count.set(self.count.get() + 1);
        let mut connection = self.connection.borrow_mut();
        let message = format!("{{\"jsonrpc\":\"2.0\",\"id\":{},\"method\":\"{method}\",\"params\":{params}}}\n", self.count.get());
        connection.get_mut().write_all(message.as_bytes())?;
        let mut line = String::new();
        if connection.read_line(&mut line)? == 0 {
            return Err(Error::new("cancelled", "MacPoly closed the connection."));
        }
        let reply = Json::parse(&line)?;
        if let Some(error) = reply.get("error") {
            let data = error.get("data");
            let text = |value: Option<&Json>| value.and_then(Json::text).unwrap_or_default().to_owned();
            return Err(Error {
                code: text(data.and_then(|d| d.get("code"))),
                message: text(error.get("message")),
                command: data.and_then(|d| d.get("command")).and_then(Json::number).map(|n| n as usize),
            });
        }
        reply.get("result").cloned().ok_or_else(incomplete)
    }

    /// Runs one command by name. The methods for each command call it.
    pub fn command<T: FromJson>(&self, name: &str, fields: &dyn Fields) -> Result<T> {
        T::from_json(&self.batch(&[Step { name, fields }])?[0]).ok_or_else(incomplete)
    }

    /// Runs up to `BATCH` commands that succeed or fail together.
    pub fn batch(&self, steps: &[Step]) -> Result<Vec<Json>> {
        let mut out = Writer::default();
        out.text.push_str("{\"commands\":[");
        for (i, step) in steps.iter().enumerate() {
            if i > 0 {
                out.text.push(',');
            }
            out.record(Some(step.name), step.fields);
        }
        out.text.push_str("]}");
        if out.endless {
            return Err(Error::new("invalid_command", "Numbers must be finite."));
        }
        match self.call("session.run", &out.text)?.get("results") {
            Some(Json::List(results)) if results.len() == steps.len() => Ok(results.clone()),
            _ => Err(incomplete()),
        }
    }

    /// Every tool that agents have, by name.
    pub fn tools(&self) -> Tools<'_> {
        Tools(self)
    }

    /// Runs one tool by its own name and waits until it is done. The methods of `Tools` call it.
    pub fn tool(&self, name: &str, settings: &dyn Fields) -> Result<ToolReply> {
        let mut out = Writer::default();
        out.record(None, &Call { name, settings });
        if out.endless {
            return Err(Error::new("invalid_command", "Numbers must be finite."));
        }
        let reply = self.call("session.tool", &out.text)?;
        let pictures = reply.get("pictures").and_then(Json::list).unwrap_or_default().iter();
        let pictures = pictures.map(|item| Some(Picture { kind: needed(item, "type")?, data: json::unpack(item.get("data")?.text()?)? }));
        Ok(ToolReply {
            result: reply.get("result").cloned().unwrap_or(Json::Null),
            notes: needed(&reply, "notes").ok_or_else(incomplete)?,
            pictures: pictures.collect::<Option<_>>().ok_or_else(incomplete)?,
            selection: needed(&reply, "selection").ok_or_else(incomplete)?,
        })
    }

    /// Adds a cube, plane, sphere, cylinder, cone or torus.
    /// Each is 2 m wide. `add_sized` takes a size.
    pub fn add(&self, name: &str, shape: &str) -> Result<Object<'_>> {
        self.add_shape(name, shape, None)
    }

    /// Adds a basic shape with this width, height and depth in meters. A plane and a circle have the height 0.
    pub fn add_sized(&self, name: &str, shape: &str, size: Vector) -> Result<Object<'_>> {
        self.add_shape(name, shape, Some(size))
    }

    fn add_shape(&self, name: &str, shape: &str, size: Option<Vector>) -> Result<Object<'_>> {
        let object = Object { id: new_id(), scene: self };
        self.object_add(ObjectAddFields { id: &object.id, mesh_id: &new_id(), name, primitive: shape, size })?;
        Ok(object)
    }

    /// Adds an object from points and faces. Faces hold point numbers, from 0.
    pub fn add_mesh(&self, name: &str, points: &[Vector], faces: &[Vec<usize>]) -> Result<Object<'_>> {
        let object = Object { id: new_id(), scene: self };
        let counts: Vec<u32> = faces.iter().map(|face| small(face.len())).collect();
        let indices: Vec<u32> = faces.iter().flatten().map(|index| small(*index)).collect();
        self.mesh_add(MeshAddFields {
            id: &object.id,
            mesh_id: &new_id(),
            name,
            positions: Buffer(points.as_flattened()),
            counts: &counts,
            indices: &indices,
            ..Default::default()
        })?;
        Ok(object)
    }

    pub fn add_material(&self, name: &str, settings: MaterialSettings) -> Result<Material<'_>> {
        let material = Material { id: new_id(), scene: self };
        self.material_add(MaterialAddFields { material_id: &material.id, name, settings: Some(&settings) })?;
        Ok(material)
    }

    /// Adds a directional, point, spot or area light. It looks at the middle of the scene.
    pub fn add_light(&self, name: &str, kind: &str, settings: LightSettings) -> Result<Object<'_>> {
        let light = Object { id: new_id(), scene: self };
        self.light_add(LightAddFields { id: &light.id, name, kind, settings: Some(&settings), ..Default::default() })?;
        Ok(light)
    }

    /// Adds a camera that pictures use from then on. It looks at the middle of the scene.
    pub fn add_camera(&self, name: &str, settings: CameraSettings) -> Result<Object<'_>> {
        let camera = Object { id: new_id(), scene: self };
        self.camera_add(CameraAddFields { id: &camera.id, name, settings: Some(&settings), ..Default::default() })?;
        Ok(camera)
    }

    /// Every object with its name.
    pub fn objects(&self) -> Result<Vec<(String, Object<'_>)>> {
        let mut found = Vec::new();
        loop {
            let page = self.objects_list(ObjectsListFields { offset: Some(found.len() as i64), count: Some(1024) })?;
            for item in &page.objects {
                let text = |key| item.get(key).and_then(Json::text).unwrap_or_default().to_owned();
                found.push((text("name"), Object { id: text("id"), scene: self }));
            }
            if found.len() as i64 >= page.total || page.objects.is_empty() {
                return Ok(found);
            }
        }
    }

    /// The one object with this name.
    pub fn find(&self, name: &str) -> Result<Object<'_>> {
        let mut found: Vec<_> = self.objects()?.into_iter().filter(|(other, _)| other == name).collect();
        match found.len() {
            1 => Ok(found.remove(0).1),
            count => Err(format!("{count} objects are named \"{name}\".").into()),
        }
    }

    /// Selects objects. The last one becomes active.
    pub fn select(&self, objects: &[Object]) -> Result<()> {
        let ids: Vec<&str> = objects.iter().map(|object| object.id.as_str()).collect();
        self.selection_set(SelectionSetFields { ids: &ids }).map(|_| ())
    }
}

/// A number that is too large stays too large, so MacPoly refuses it.
fn small(number: usize) -> u32 {
    number.try_into().unwrap_or(u32::MAX)
}

fn incomplete() -> Error {
    Error::new("invalid_reply", "MacPoly sent an incomplete reply.")
}

/// An object in the scene.
#[derive(Clone)]
pub struct Object<'a> {
    pub id: String,
    pub scene: &'a Scene,
}

/// A named surface.
#[derive(Clone)]
pub struct Material<'a> {
    pub id: String,
    pub scene: &'a Scene,
}

/// A live change to an object's shape.
#[derive(Clone)]
pub struct Modifier<'a> {
    pub id: String,
    pub object: Object<'a>,
}

/// A position, rotation and scale. Parts that are left out stay as they are.
#[derive(Clone, Copy, Default)]
pub struct Place {
    pub position: Option<Vector>,
    pub rotation: Option<Quaternion>,
    pub scale: Option<Vector>,
}

/// The parts of a mesh an operation works on. Numbers start at 0, in the order of `Object::read_mesh`.
#[derive(Clone, Copy)]
pub enum Parts<'a> {
    All,
    /// What the previous operation on the object made.
    LastResult,
    Faces(&'a [usize]),
    Edges(&'a [usize]),
    Vertices(&'a [usize]),
}

/// `Extrude`, `Bevel`, `Inset` or another operation for `Object::edit`.
pub trait MeshOperation: Fields {
    fn name(&self) -> &'static str;
}

/// `BevelModifier`, `MirrorModifier` or another kind for `Object::add_modifier`.
pub trait ModifierKind: Fields {
    fn name(&self) -> &'static str;
}

impl<'a> Object<'a> {
    /// The name, position, rotation, scale and parent.
    pub fn read(&self) -> Result<ObjectGetResult> {
        self.scene.object_get(ObjectGetFields { id: &self.id })
    }

    /// Puts the object in a place.
    pub fn place(&self, place: Place) -> Result<()> {
        self.scene.object_transform(ObjectTransformFields {
            id: &self.id,
            translation: place.position,
            rotation: place.rotation,
            scale: place.scale,
        })
    }

    /// Points it at a place. Lights and cameras shine and look there.
    pub fn look_at(&self, point: Vector) -> Result<()> {
        self.scene.object_look_at(ObjectLookAtFields { id: &self.id, look_at: point })
    }

    /// Changes a light. Settings that are left out stay as they are.
    pub fn change_light(&self, settings: LightSettings) -> Result<()> {
        self.scene.light_set(LightSetFields { id: &self.id, settings: &settings })
    }

    /// Changes a camera. Settings that are left out stay as they are.
    pub fn change_camera(&self, settings: CameraSettings) -> Result<()> {
        self.scene.camera_set(CameraSetFields { id: &self.id, settings: Some(&settings), ..Default::default() })
    }

    pub fn rename(&self, name: &str) -> Result<()> {
        self.scene.object_rename(ObjectRenameFields { id: &self.id, name })
    }

    /// Deletes the object and keeps its children.
    pub fn remove(self) -> Result<()> {
        self.scene.object_remove(ObjectRemoveFields { ids: &[&self.id] })
    }

    /// Puts the object under a parent without moving it.
    pub fn set_parent(&self, parent: &Object) -> Result<()> {
        self.scene.object_parent(ObjectParentFields { id: &self.id, parent_id: Some(&parent.id), ..Default::default() })
    }

    /// Puts a material in the first slot.
    pub fn set_material(&self, material: &Material) -> Result<()> {
        self.scene.material_assign(MaterialAssignFields { id: &self.id, material_id: &material.id, ..Default::default() })
    }

    /// The points, and the faces as point numbers.
    pub fn read_mesh(&self) -> Result<(Vec<Vector>, Vec<Vec<usize>>)> {
        let data = self.scene.mesh_read(MeshReadFields { id: &self.id, ..Default::default() })?;
        let mut corners = data.indices.iter().map(|index| *index as usize);
        let faces = data.counts.iter().map(|count| corners.by_ref().take(*count as usize).collect()).collect();
        Ok((data.positions.as_chunks().0.to_vec(), faces))
    }

    /// Runs one mesh operation: `seat.edit(Parts::Faces(&[0]), &Extrude { distance: 0.1, ..Default::default() })`.
    pub fn edit(&self, parts: Parts, operation: &impl MeshOperation) -> Result<()> {
        let mut fields = MeshEditFields { id: &self.id, operation: operation.name(), settings: Some(operation), ..Default::default() };
        match parts {
            Parts::All => fields.target = Some("all"),
            Parts::LastResult => fields.target = Some("result"),
            Parts::Faces(numbers) => fields.faces = Some(numbers),
            Parts::Edges(numbers) => fields.edges = Some(numbers),
            Parts::Vertices(numbers) => fields.vertices = Some(numbers),
        }
        self.scene.mesh_edit(fields).map(|_| ())
    }

    /// Adds a modifier after the others.
    pub fn add_modifier(&self, kind: &impl ModifierKind) -> Result<Modifier<'a>> {
        let modifier = Modifier { id: new_id(), object: self.clone() };
        self.scene.modifier_add(ModifierAddFields {
            id: &self.id,
            modifier_id: &modifier.id,
            kind: kind.name(),
            settings: Some(kind),
            ..Default::default()
        })?;
        Ok(modifier)
    }
}

impl Modifier<'_> {
    /// Makes the modifier, and those above it, part of the mesh.
    pub fn apply(self) -> Result<()> {
        self.object.scene.modifier_apply(ModifierApplyFields { id: &self.object.id, modifier_id: &self.id }).map(|_| ())
    }
}

impl Material<'_> {
    /// Settings that are left out stay as they are.
    pub fn change(&self, settings: MaterialSettings) -> Result<()> {
        self.scene.material_set(MaterialSetFields { material_id: &self.id, settings: Some(&settings), ..Default::default() })
    }
}

struct Open<'a>(&'a str, &'a [&'a str]);
impl Fields for Open<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("token", &self.0);
        out.field("protocol", &PROTOCOL);
        out.field("client", &"rust");
        if !self.1.is_empty() {
            out.field("permissions", &self.1);
        }
    }
}
struct Label<'a>(&'a str);
impl Fields for Label<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("label", &self.0);
    }
}
fn text(fields: &dyn Fields) -> String {
    let mut out = Writer::default();
    out.record(None, fields);
    out.text
}

/// Opens the project MacPoly started this program for and calls `work`. The
/// label names the undo step. With an empty list, MacPoly works out from the
/// script what it needs.
pub fn try_run(label: &str, needs: &[Permission], work: impl FnOnce(&Scene) -> Result<()>) -> Result<()> {
    let (Ok(path), Ok(token)) = (std::env::var("MACPOLY_SOCKET"), std::env::var("MACPOLY_TOKEN")) else {
        return Err("Run this script in MacPoly, or with: macpoly script run <script> --project <project> --preview".into());
    };
    // Without session.finish, MacPoly drops the copy.
    let scene = Scene { connection: RefCell::new(BufReader::new(UnixStream::connect(path)?)), count: Cell::new(0) };
    let needs: Vec<&str> = needs.iter().map(|permission| permission.name()).collect();
    scene.call("session.open", &text(&Open(&token, &needs)))?;
    work(&scene)?;
    scene.call("session.finish", &text(&Label(label)))?;
    Ok(())
}

/// `try_run` for a whole program. It prints an error and exits with status 1.
pub fn run(label: &str, needs: &[Permission], work: impl FnOnce(&Scene) -> Result<()>) {
    if let Err(error) = try_run(label, needs, work) {
        eprintln!("{error}");
        std::process::exit(1);
    }
}
