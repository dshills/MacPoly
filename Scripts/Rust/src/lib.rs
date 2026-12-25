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
        pages(|offset| {
            let page = self.objects_list(ObjectsListFields { offset: Some(offset), count: Some(1024) })?;
            Ok((page.total, named(&page.objects, |id| Object { id, scene: self })))
        })
    }

    /// The one object with this name.
    pub fn find(&self, name: &str) -> Result<Object<'_>> {
        only("objects", name, self.objects()?, |object| &object.id)
    }

    /// Every material with its name.
    pub fn materials(&self) -> Result<Vec<(String, Material<'_>)>> {
        pages(|offset| {
            let page = self.materials_list(MaterialsListFields { offset: Some(offset), count: Some(1024) })?;
            Ok((page.total, named(&page.materials, |id| Material { id, scene: self })))
        })
    }

    /// The one material with this name.
    pub fn find_material(&self, name: &str) -> Result<Material<'_>> {
        only("materials", name, self.materials()?, |material| &material.id)
    }

    /// Deletes every material that no object uses.
    pub fn remove_unused_materials(&self) -> Result<()> {
        self.materials_remove_unused().map(|_| ())
    }

    pub fn add_collection(&self, name: &str) -> Result<Collection<'_>> {
        let collection = Collection { id: new_id(), scene: self };
        self.collection_add(CollectionAddFields { collection_id: &collection.id, name, ..Default::default() })?;
        Ok(collection)
    }

    /// Every collection with its name.
    pub fn collections(&self) -> Result<Vec<(String, Collection<'_>)>> {
        pages(|offset| {
            let page = self.collections_list(CollectionsListFields { offset: Some(offset), count: Some(1024) })?;
            Ok((page.total, named(&page.collections, |id| Collection { id, scene: self })))
        })
    }

    /// The one collection with this name.
    pub fn find_collection(&self, name: &str) -> Result<Collection<'_>> {
        only("collections", name, self.collections()?, |collection| &collection.id)
    }

    /// The selected objects. The last one is active.
    pub fn selection(&self) -> Result<Vec<Object<'_>>> {
        Ok(self.selection_get()?.ids.into_iter().map(|id| Object { id, scene: self }).collect())
    }

    /// Selects objects. The last one becomes active.
    pub fn select(&self, objects: &[Object]) -> Result<()> {
        let ids: Vec<&str> = objects.iter().map(|object| object.id.as_str()).collect();
        self.selection_set(SelectionSetFields { ids: &ids }).map(|_| ())
    }
}

/// The things in a list, with their names.
fn named<T>(records: &[Json], make: impl Fn(String) -> T) -> Vec<(String, T)> {
    let text = |item: &Json, key| item.get(key).and_then(Json::text).unwrap_or_default().to_owned();
    records.iter().map(|item| (text(item, "name"), make(text(item, "id")))).collect()
}

/// Reads a list to its end, one page after another.
fn pages<T>(page: impl Fn(i64) -> Result<(i64, Vec<T>)>) -> Result<Vec<T>> {
    let mut found = Vec::new();
    loop {
        let (total, mut more) = page(found.len() as i64)?;
        let is_last = more.is_empty();
        found.append(&mut more);
        if is_last || found.len() as i64 >= total {
            return Ok(found);
        }
    }
}

fn only<T>(kind: &str, name: &str, all: Vec<(String, T)>, id: impl Fn(&T) -> &str) -> Result<T> {
    let mut found: Vec<T> = all.into_iter().filter(|(other, _)| other == name).map(|(_, item)| item).collect();
    match found.len() {
        0 => Err(format!("No {kind} are named \"{name}\".").into()),
        1 => Ok(found.remove(0)),
        count => {
            let ids: Vec<&str> = found.iter().take(8).map(id).collect();
            Err(format!("{count} {kind} are named \"{name}\". Use the ID of the one you mean: {}", ids.join(", ")).into())
        }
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

/// A named group of objects.
#[derive(Clone)]
pub struct Collection<'a> {
    pub id: String,
    pub scene: &'a Scene,
}

/// The shape of an object.
#[derive(Clone)]
pub struct Mesh<'a>(Object<'a>);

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
    /// Around x, y and z, in place of `rotation`.
    pub degrees: Option<Vector>,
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
    /// In words, such as "top rim" or "vertical edges". Still right after the shape changed.
    Named(&'a str),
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
            degrees: place.degrees,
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

    /// Empties the first material slot.
    pub fn clear_material(&self) -> Result<()> {
        self.scene.material_unassign(MaterialUnassignFields { id: &self.id, ..Default::default() })
    }

    /// Takes the object out of its parent without moving it.
    pub fn clear_parent(&self) -> Result<()> {
        self.scene.object_parent(ObjectParentFields { id: &self.id, ..Default::default() })
    }

    pub fn show(&self, visible: bool) -> Result<()> {
        self.scene.object_visibility(ObjectVisibilityFields { ids: &[&self.id], visible })
    }

    /// Locks it so that it cannot be changed, or unlocks it.
    pub fn lock(&self, locked: bool) -> Result<()> {
        self.scene.object_lock(ObjectLockFields { ids: &[&self.id], locked })
    }

    pub fn set_collection(&self, collection: &Collection) -> Result<()> {
        self.scene.object_collection(ObjectCollectionFields { ids: &[&self.id], collection_id: &collection.id })
    }

    /// Its modifiers, first to last, with their names.
    pub fn modifiers(&self) -> Result<Vec<(String, Modifier<'a>)>> {
        let list = self.scene.modifiers_list(ModifiersListFields { id: &self.id })?;
        Ok(named(&list.modifiers, |id| Modifier { id, object: self.clone() }))
    }

    pub fn mesh(&self) -> Mesh<'a> {
        Mesh(self.clone())
    }

    /// The same as `mesh().read()`.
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
            Parts::Named(words) => fields.part = Some(words),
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

impl Mesh<'_> {
    /// The points, and the faces as point numbers.
    pub fn read(&self) -> Result<(Vec<Vector>, Vec<Vec<usize>>)> {
        self.0.read_mesh()
    }

    /// Gives the object other points and faces.
    pub fn replace(&self, points: &[Vector], faces: &[Vec<usize>]) -> Result<()> {
        let counts: Vec<u32> = faces.iter().map(|face| small(face.len())).collect();
        let indices: Vec<u32> = faces.iter().flatten().map(|index| small(*index)).collect();
        let positions = Buffer(points.as_flattened());
        self.0.scene.mesh_replace(MeshReplaceFields { id: &self.0.id, positions, counts: &counts, indices: &indices, ..Default::default() }).map(|_| ())
    }

    /// Brings it down to a number of triangles. Vertex groups or bones named in `protect` keep more detail.
    /// `Scene::mesh_reduce` has every setting.
    pub fn reduce(&self, triangles: i64, protect: &[&str]) -> Result<()> {
        let protect = (!protect.is_empty()).then_some(protect);
        self.0.scene.mesh_reduce(MeshReduceFields { id: &self.0.id, triangles, protect, ..Default::default() }).map(|_| ())
    }

    /// The same as `Object::edit`.
    pub fn edit(&self, parts: Parts, operation: &impl MeshOperation) -> Result<()> {
        self.0.edit(parts, operation)
    }
}

impl Collection<'_> {
    fn set(&self, fields: CollectionSetFields) -> Result<()> {
        self.scene.collection_set(CollectionSetFields { collection_id: &self.id, ..fields })
    }

    pub fn rename(&self, name: &str) -> Result<()> {
        self.set(CollectionSetFields { name: Some(name), ..Default::default() })
    }

    /// Shows or hides its objects.
    pub fn show(&self, visible: bool) -> Result<()> {
        self.set(CollectionSetFields { visible: Some(visible), ..Default::default() })
    }

    /// Locks its objects so that they cannot be changed, or unlocks them.
    pub fn lock(&self, locked: bool) -> Result<()> {
        self.set(CollectionSetFields { locked: Some(locked), ..Default::default() })
    }

    /// Puts it inside another collection.
    pub fn set_parent(&self, parent: &Collection) -> Result<()> {
        self.set(CollectionSetFields { parent_collection_id: Some(&parent.id), ..Default::default() })
    }
}

impl Modifier<'_> {
    pub fn rename(&self, name: &str) -> Result<()> {
        self.object.scene.modifier_set(ModifierSetFields { id: &self.object.id, modifier_id: &self.id, name: Some(name), ..Default::default() })
    }

    /// Turns it on or off.
    pub fn enable(&self, enabled: bool) -> Result<()> {
        self.object.scene.modifier_set(ModifierSetFields { id: &self.object.id, modifier_id: &self.id, enabled: Some(enabled), ..Default::default() })
    }

    /// Moves it to another place in the list, from 0.
    pub fn move_to(&self, index: i64) -> Result<()> {
        self.object.scene.modifier_move(ModifierMoveFields { id: &self.object.id, modifier_id: &self.id, index })
    }

    pub fn remove(self) -> Result<()> {
        self.object.scene.modifier_remove(ModifierRemoveFields { id: &self.object.id, modifier_id: &self.id })
    }

    /// Makes the modifier, and those above it, part of the mesh.
    pub fn apply(self) -> Result<()> {
        self.object.scene.modifier_apply(ModifierApplyFields { id: &self.object.id, modifier_id: &self.id }).map(|_| ())
    }
}

impl<'a> Material<'a> {
    pub fn rename(&self, name: &str) -> Result<()> {
        self.scene.material_set(MaterialSetFields { material_id: &self.id, name: Some(name), ..Default::default() })
    }

    /// Uses an image of the project as a texture.
    pub fn set_texture(&self, channel: &str, image_id: &str, settings: TextureSettings) -> Result<()> {
        self.scene.material_texture(MaterialTextureFields { material_id: &self.id, channel, image_id, settings: Some(&settings) })
    }

    pub fn clear_texture(&self, channel: &str) -> Result<()> {
        self.scene.material_clear_texture(MaterialClearTextureFields { material_id: &self.id, channel })
    }

    pub fn copy(&self) -> Result<Material<'a>> {
        let copy = Material { id: new_id(), scene: self.scene };
        self.scene.material_copy(MaterialCopyFields { material_id: &self.id, new_material_id: &copy.id, ..Default::default() })?;
        Ok(copy)
    }

    /// Deletes it. No object may use it.
    pub fn remove(self) -> Result<()> {
        self.scene.material_remove(MaterialRemoveFields { material_id: &self.id })
    }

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
