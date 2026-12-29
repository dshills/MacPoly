// Written by Scripts/scripting/generate.py from Schemas/scripting-v1.json. Do not edit.

use crate::*;

pub(crate) const PROTOCOL: i64 = 1;
/// The most steps of one batch.
pub const BATCH: usize = 512;

/// Something a script can ask for. Ask only for what it needs.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Permission {
    ReadDocument,
    EditDocument,
    ReadMesh,
    EditMesh,
    ReadMaterial,
    EditMaterial,
    ReadModifier,
    EditModifier,
    RunTools,
}

impl Permission {
    pub fn name(self) -> &'static str {
        match self {
            Permission::ReadDocument => "document.read",
            Permission::EditDocument => "document.edit",
            Permission::ReadMesh => "mesh.read",
            Permission::EditMesh => "mesh.edit",
            Permission::ReadMaterial => "material.read",
            Permission::EditMaterial => "material.edit",
            Permission::ReadModifier => "modifier.read",
            Permission::EditModifier => "modifier.edit",
            Permission::RunTools => "tools.run",
        }
    }
}

/// What capabilities returns.
#[derive(Clone, Debug)]
pub struct CapabilitiesResult {
    pub operations: Vec<String>,
    pub properties: Vec<String>,
    pub mesh_operations: Vec<String>,
    pub modifiers: Vec<String>,
    pub limits: Json,
    pub geometry: Json,
    pub events: Vec<String>,
}

impl FromJson for CapabilitiesResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CapabilitiesResult {
            operations: needed(json, "operations")?,
            properties: needed(json, "properties")?,
            mesh_operations: needed(json, "meshOperations")?,
            modifiers: needed(json, "modifiers")?,
            limits: needed(json, "limits")?,
            geometry: needed(json, "geometry")?,
            events: needed(json, "events")?,
        })
    }
}

/// The fields of objects.list.
#[derive(Clone, Copy, Default)]
pub struct ObjectsListFields {
    pub offset: Option<i64>,
    pub count: Option<i64>,
}

impl Fields for ObjectsListFields {
    fn write(&self, out: &mut Writer) {
        out.optional("offset", &self.offset);
        out.optional("count", &self.count);
    }
}

/// What objects.list returns.
#[derive(Clone, Debug)]
pub struct ObjectsListResult {
    pub total: i64,
    pub objects: Vec<Json>,
}

impl FromJson for ObjectsListResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ObjectsListResult {
            total: needed(json, "total")?,
            objects: needed(json, "objects")?,
        })
    }
}

/// The fields of object.get.
#[derive(Clone, Copy, Default)]
pub struct ObjectGetFields<'a> {
    pub id: &'a str,
}

impl Fields for ObjectGetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
    }
}

/// What object.get returns.
#[derive(Clone, Debug)]
pub struct ObjectGetResult {
    pub id: String,
    pub name: String,
    pub translation: Vector,
    pub rotation: Quaternion,
    pub degrees: Vector,
    pub scale: Vector,
    pub visible: bool,
    pub mesh_id: Option<String>,
    pub parent_id: Option<String>,
}

impl FromJson for ObjectGetResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ObjectGetResult {
            id: needed(json, "id")?,
            name: needed(json, "name")?,
            translation: needed(json, "translation")?,
            rotation: needed(json, "rotation")?,
            degrees: needed(json, "degrees")?,
            scale: needed(json, "scale")?,
            visible: needed(json, "visible")?,
            mesh_id: maybe(json, "meshID")?,
            parent_id: maybe(json, "parentID")?,
        })
    }
}

/// The fields of object.add.
#[derive(Clone, Copy, Default)]
pub struct ObjectAddFields<'a> {
    pub id: &'a str,
    pub mesh_id: &'a str,
    pub name: &'a str,
    /// cube, plane, sphere, cylinder, cone, torus, circle, geoSphere
    pub primitive: &'a str,
    pub size: Option<Vector>,
}

impl Fields for ObjectAddFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("meshID", &self.mesh_id);
        out.field("name", &self.name);
        out.field("primitive", &self.primitive);
        out.optional("size", &self.size);
    }
}

/// What object.add returns.
#[derive(Clone, Debug)]
pub struct ObjectAddResult {
    pub id: String,
    pub mesh_id: String,
    pub name: String,
}

impl FromJson for ObjectAddResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ObjectAddResult {
            id: needed(json, "id")?,
            mesh_id: needed(json, "meshID")?,
            name: needed(json, "name")?,
        })
    }
}

/// The fields of object.rename.
#[derive(Clone, Copy, Default)]
pub struct ObjectRenameFields<'a> {
    pub id: &'a str,
    pub name: &'a str,
}

impl Fields for ObjectRenameFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("name", &self.name);
    }
}

/// The fields of object.transform.
#[derive(Clone, Copy, Default)]
pub struct ObjectTransformFields<'a> {
    pub id: &'a str,
    pub translation: Option<Vector>,
    pub rotation: Option<Quaternion>,
    pub degrees: Option<Vector>,
    pub scale: Option<Vector>,
}

impl Fields for ObjectTransformFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("translation", &self.translation);
        out.optional("rotation", &self.rotation);
        out.optional("degrees", &self.degrees);
        out.optional("scale", &self.scale);
    }
}

/// The fields of object.parent.
#[derive(Clone, Copy, Default)]
pub struct ObjectParentFields<'a> {
    pub id: &'a str,
    pub parent_id: Option<&'a str>,
    pub preserve_world: Option<bool>,
}

impl Fields for ObjectParentFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("parentID", &self.parent_id);
        out.optional("preserveWorld", &self.preserve_world);
    }
}

/// The fields of object.visibility.
#[derive(Clone, Copy, Default)]
pub struct ObjectVisibilityFields<'a> {
    pub ids: &'a [&'a str],
    pub visible: bool,
}

impl Fields for ObjectVisibilityFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.field("visible", &self.visible);
    }
}

/// The fields of object.lock.
#[derive(Clone, Copy, Default)]
pub struct ObjectLockFields<'a> {
    pub ids: &'a [&'a str],
    pub locked: bool,
}

impl Fields for ObjectLockFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.field("locked", &self.locked);
    }
}

/// The fields of object.collection.
#[derive(Clone, Copy, Default)]
pub struct ObjectCollectionFields<'a> {
    pub ids: &'a [&'a str],
    pub collection_id: &'a str,
}

impl Fields for ObjectCollectionFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.field("collectionID", &self.collection_id);
    }
}

/// The fields of objects.set.
#[derive(Clone, Copy, Default)]
pub struct ObjectsSetFields<'a> {
    pub ids: &'a [&'a str],
    pub visible: Option<bool>,
    pub render_visible: Option<bool>,
    pub locked: Option<bool>,
    /// place, light, camera
    pub part: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for ObjectsSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.optional("visible", &self.visible);
        out.optional("renderVisible", &self.render_visible);
        out.optional("locked", &self.locked);
        out.optional("part", &self.part);
        out.optional("settings", &self.settings);
    }
}

/// What objects.set returns.
#[derive(Clone, Debug)]
pub struct ObjectsSetResult {
    pub ids: Vec<String>,
    pub skipped: Vec<String>,
}

impl FromJson for ObjectsSetResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ObjectsSetResult {
            ids: needed(json, "ids")?,
            skipped: needed(json, "skipped")?,
        })
    }
}

/// The fields of objects.material.
#[derive(Clone, Copy, Default)]
pub struct ObjectsMaterialFields<'a> {
    pub ids: &'a [&'a str],
    pub slot: Option<i64>,
    pub material_id: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for ObjectsMaterialFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.optional("slot", &self.slot);
        out.optional("materialID", &self.material_id);
        out.optional("settings", &self.settings);
    }
}

/// What objects.material returns.
#[derive(Clone, Debug)]
pub struct ObjectsMaterialResult {
    pub ids: Vec<String>,
    pub skipped: Vec<String>,
}

impl FromJson for ObjectsMaterialResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ObjectsMaterialResult {
            ids: needed(json, "ids")?,
            skipped: needed(json, "skipped")?,
        })
    }
}

/// The fields of objects.modifier.
#[derive(Clone, Copy, Default)]
pub struct ObjectsModifierFields<'a> {
    pub ids: &'a [&'a str],
    pub kind: &'a str,
    pub index: Option<i64>,
    pub enabled: Option<bool>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for ObjectsModifierFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.field("kind", &self.kind);
        out.optional("index", &self.index);
        out.optional("enabled", &self.enabled);
        out.optional("settings", &self.settings);
    }
}

/// What objects.modifier returns.
#[derive(Clone, Debug)]
pub struct ObjectsModifierResult {
    pub ids: Vec<String>,
    pub skipped: Vec<String>,
}

impl FromJson for ObjectsModifierResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ObjectsModifierResult {
            ids: needed(json, "ids")?,
            skipped: needed(json, "skipped")?,
        })
    }
}

/// The fields of scene.arrange.
#[derive(Clone, Copy, Default)]
pub struct SceneArrangeFields<'a> {
    pub ids: Option<&'a [&'a str]>,
    pub collection_i_ds: Option<&'a [&'a str]>,
    /// before, after, inside
    pub place: &'a str,
    pub to_object_id: Option<&'a str>,
    pub to_collection_id: Option<&'a str>,
}

impl Fields for SceneArrangeFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("ids", &self.ids);
        out.optional("collectionIDs", &self.collection_i_ds);
        out.field("place", &self.place);
        out.optional("toObjectID", &self.to_object_id);
        out.optional("toCollectionID", &self.to_collection_id);
    }
}

/// The fields of object.remove.
#[derive(Clone, Copy, Default)]
pub struct ObjectRemoveFields<'a> {
    pub ids: &'a [&'a str],
}

impl Fields for ObjectRemoveFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
    }
}

/// The fields of collections.list.
#[derive(Clone, Copy, Default)]
pub struct CollectionsListFields {
    pub offset: Option<i64>,
    pub count: Option<i64>,
}

impl Fields for CollectionsListFields {
    fn write(&self, out: &mut Writer) {
        out.optional("offset", &self.offset);
        out.optional("count", &self.count);
    }
}

/// What collections.list returns.
#[derive(Clone, Debug)]
pub struct CollectionsListResult {
    pub total: i64,
    pub collections: Vec<Json>,
}

impl FromJson for CollectionsListResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CollectionsListResult {
            total: needed(json, "total")?,
            collections: needed(json, "collections")?,
        })
    }
}

/// The fields of collection.add.
#[derive(Clone, Copy, Default)]
pub struct CollectionAddFields<'a> {
    pub collection_id: &'a str,
    pub name: &'a str,
    pub parent_collection_id: Option<&'a str>,
}

impl Fields for CollectionAddFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("collectionID", &self.collection_id);
        out.field("name", &self.name);
        out.optional("parentCollectionID", &self.parent_collection_id);
    }
}

/// What collection.add returns.
#[derive(Clone, Debug)]
pub struct CollectionAddResult {
    pub collection_id: String,
    pub name: String,
}

impl FromJson for CollectionAddResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CollectionAddResult {
            collection_id: needed(json, "collectionID")?,
            name: needed(json, "name")?,
        })
    }
}

/// The fields of collection.set.
#[derive(Clone, Copy, Default)]
pub struct CollectionSetFields<'a> {
    pub collection_id: &'a str,
    pub name: Option<&'a str>,
    pub parent_collection_id: Option<&'a str>,
    pub visible: Option<bool>,
    pub render_visible: Option<bool>,
    pub locked: Option<bool>,
}

impl Fields for CollectionSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("collectionID", &self.collection_id);
        out.optional("name", &self.name);
        out.optional("parentCollectionID", &self.parent_collection_id);
        out.optional("visible", &self.visible);
        out.optional("renderVisible", &self.render_visible);
        out.optional("locked", &self.locked);
    }
}

/// What selection.get returns.
#[derive(Clone, Debug)]
pub struct SelectionGetResult {
    pub ids: Vec<String>,
}

impl FromJson for SelectionGetResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(SelectionGetResult { ids: needed(json, "ids")? })
    }
}

/// The fields of selection.set.
#[derive(Clone, Copy, Default)]
pub struct SelectionSetFields<'a> {
    pub ids: &'a [&'a str],
}

impl Fields for SelectionSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
    }
}

/// What selection.set returns.
#[derive(Clone, Debug)]
pub struct SelectionSetResult {
    pub count: i64,
}

impl FromJson for SelectionSetResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(SelectionSetResult {
            count: needed(json, "count")?,
        })
    }
}

/// The fields of property.get.
#[derive(Clone, Copy, Default)]
pub struct PropertyGetFields<'a> {
    pub id: &'a str,
    /// translation.x, translation.y, translation.z, scale.x, scale.y, scale.z
    pub property: &'a str,
}

impl Fields for PropertyGetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("property", &self.property);
    }
}

/// What property.get returns.
#[derive(Clone, Debug)]
pub struct PropertyGetResult {
    pub value: f64,
}

impl FromJson for PropertyGetResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(PropertyGetResult {
            value: needed(json, "value")?,
        })
    }
}

/// The fields of property.set.
#[derive(Clone, Copy, Default)]
pub struct PropertySetFields<'a> {
    pub id: &'a str,
    /// translation.x, translation.y, translation.z, scale.x, scale.y, scale.z
    pub property: &'a str,
    pub value: f64,
}

impl Fields for PropertySetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("property", &self.property);
        out.field("value", &self.value);
    }
}

/// What property.set returns.
#[derive(Clone, Debug)]
pub struct PropertySetResult {
    pub value: f64,
}

impl FromJson for PropertySetResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(PropertySetResult {
            value: needed(json, "value")?,
        })
    }
}

/// The fields of mesh.read.
#[derive(Clone, Copy, Default)]
pub struct MeshReadFields<'a> {
    pub id: &'a str,
    pub include: Option<&'a [&'a str]>,
}

impl Fields for MeshReadFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("include", &self.include);
    }
}

/// What mesh.read returns.
#[derive(Clone, Debug)]
pub struct MeshReadResult {
    pub mesh_id: String,
    pub positions: Vec<f64>,
    pub counts: Vec<u32>,
    pub indices: Vec<u32>,
    pub uvs: Option<Vec<f32>>,
    pub colors: Option<Vec<f32>>,
    pub materials: Option<Vec<u32>>,
    pub edges: Option<Vec<u32>>,
    pub edge_flags: Option<Vec<u32>>,
}

impl FromJson for MeshReadResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MeshReadResult {
            mesh_id: needed(json, "meshID")?,
            positions: needed(json, "positions")?,
            counts: needed(json, "counts")?,
            indices: needed(json, "indices")?,
            uvs: maybe(json, "uvs")?,
            colors: maybe(json, "colors")?,
            materials: maybe(json, "materials")?,
            edges: maybe(json, "edges")?,
            edge_flags: maybe(json, "edgeFlags")?,
        })
    }
}

/// The fields of mesh.add.
#[derive(Clone, Copy, Default)]
pub struct MeshAddFields<'a> {
    pub id: &'a str,
    pub mesh_id: &'a str,
    pub name: &'a str,
    pub positions: Buffer<'a>,
    pub counts: &'a [u32],
    pub indices: &'a [u32],
    pub uvs: Option<&'a [f32]>,
    pub colors: Option<&'a [f32]>,
    pub materials: Option<&'a [u32]>,
}

impl Fields for MeshAddFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("meshID", &self.mesh_id);
        out.field("name", &self.name);
        out.field("positions", &self.positions);
        out.field("counts", &self.counts);
        out.field("indices", &self.indices);
        out.optional("uvs", &self.uvs);
        out.optional("colors", &self.colors);
        out.optional("materials", &self.materials);
    }
}

/// What mesh.add returns.
#[derive(Clone, Debug)]
pub struct MeshAddResult {
    pub id: String,
    pub mesh_id: String,
    pub name: String,
}

impl FromJson for MeshAddResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MeshAddResult {
            id: needed(json, "id")?,
            mesh_id: needed(json, "meshID")?,
            name: needed(json, "name")?,
        })
    }
}

/// The fields of mesh.replace.
#[derive(Clone, Copy, Default)]
pub struct MeshReplaceFields<'a> {
    pub id: &'a str,
    pub positions: Buffer<'a>,
    pub counts: &'a [u32],
    pub indices: &'a [u32],
    pub uvs: Option<&'a [f32]>,
    pub colors: Option<&'a [f32]>,
    pub materials: Option<&'a [u32]>,
}

impl Fields for MeshReplaceFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("positions", &self.positions);
        out.field("counts", &self.counts);
        out.field("indices", &self.indices);
        out.optional("uvs", &self.uvs);
        out.optional("colors", &self.colors);
        out.optional("materials", &self.materials);
    }
}

/// What mesh.replace returns.
#[derive(Clone, Debug)]
pub struct MeshReplaceResult {
    pub vertex_count: i64,
    pub edge_count: i64,
    pub face_count: i64,
}

impl FromJson for MeshReplaceResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MeshReplaceResult {
            vertex_count: needed(json, "vertexCount")?,
            edge_count: needed(json, "edgeCount")?,
            face_count: needed(json, "faceCount")?,
        })
    }
}

/// The fields of mesh.positions.
#[derive(Clone, Copy, Default)]
pub struct MeshPositionsFields<'a> {
    pub id: &'a str,
    pub positions: Buffer<'a>,
}

impl Fields for MeshPositionsFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("positions", &self.positions);
    }
}

/// The fields of mesh.edit.
#[derive(Clone, Copy, Default)]
pub struct MeshEditFields<'a> {
    pub id: &'a str,
    pub operation: &'a str,
    pub part: Option<&'a str>,
    pub vertices: Option<&'a [usize]>,
    pub edges: Option<&'a [usize]>,
    pub faces: Option<&'a [usize]>,
    /// all, result
    pub target: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for MeshEditFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("operation", &self.operation);
        out.optional("part", &self.part);
        out.optional("vertices", &self.vertices);
        out.optional("edges", &self.edges);
        out.optional("faces", &self.faces);
        out.optional("target", &self.target);
        out.optional("settings", &self.settings);
    }
}

/// What mesh.edit returns.
#[derive(Clone, Debug)]
pub struct MeshEditResult {
    pub vertex_count: i64,
    pub edge_count: i64,
    pub face_count: i64,
    pub result_count: i64,
}

impl FromJson for MeshEditResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MeshEditResult {
            vertex_count: needed(json, "vertexCount")?,
            edge_count: needed(json, "edgeCount")?,
            face_count: needed(json, "faceCount")?,
            result_count: needed(json, "resultCount")?,
        })
    }
}

/// The fields of mesh.reduce.
#[derive(Clone, Copy, Default)]
pub struct MeshReduceFields<'a> {
    pub id: &'a str,
    pub triangles: i64,
    pub protect: Option<&'a [&'a str]>,
    pub protection: Option<f64>,
    pub symmetric: Option<bool>,
}

impl Fields for MeshReduceFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("triangles", &self.triangles);
        out.optional("protect", &self.protect);
        out.optional("protection", &self.protection);
        out.optional("symmetric", &self.symmetric);
    }
}

/// What mesh.reduce returns.
#[derive(Clone, Debug)]
pub struct MeshReduceResult {
    pub vertex_count: i64,
    pub edge_count: i64,
    pub face_count: i64,
    pub triangles: i64,
    pub before: i64,
    pub notes: Vec<String>,
}

impl FromJson for MeshReduceResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MeshReduceResult {
            vertex_count: needed(json, "vertexCount")?,
            edge_count: needed(json, "edgeCount")?,
            face_count: needed(json, "faceCount")?,
            triangles: needed(json, "triangles")?,
            before: needed(json, "before")?,
            notes: needed(json, "notes")?,
        })
    }
}

/// The fields of mesh.layers.
#[derive(Clone, Copy, Default)]
pub struct MeshLayersFields<'a> {
    pub id: &'a str,
}

impl Fields for MeshLayersFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
    }
}

/// What mesh.layers returns.
#[derive(Clone, Debug)]
pub struct MeshLayersResult {
    pub uv: Vec<Json>,
    pub color: Vec<Json>,
}

impl FromJson for MeshLayersResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MeshLayersResult {
            uv: needed(json, "uv")?,
            color: needed(json, "color")?,
        })
    }
}

/// The fields of mesh.addLayer.
#[derive(Clone, Copy, Default)]
pub struct MeshAddLayerFields<'a> {
    pub id: &'a str,
    /// uv, color
    pub layer: &'a str,
    pub name: &'a str,
}

impl Fields for MeshAddLayerFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("layer", &self.layer);
        out.field("name", &self.name);
    }
}

/// What mesh.addLayer returns.
#[derive(Clone, Debug)]
pub struct MeshAddLayerResult {
    pub layer_id: i64,
}

impl FromJson for MeshAddLayerResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MeshAddLayerResult {
            layer_id: needed(json, "layerID")?,
        })
    }
}

/// The fields of mesh.setLayer.
#[derive(Clone, Copy, Default)]
pub struct MeshSetLayerFields<'a> {
    pub id: &'a str,
    /// uv, color
    pub layer: &'a str,
    pub layer_id: i64,
    pub name: Option<&'a str>,
    pub index: Option<i64>,
    pub active: Option<bool>,
    pub render: Option<bool>,
}

impl Fields for MeshSetLayerFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("layer", &self.layer);
        out.field("layerID", &self.layer_id);
        out.optional("name", &self.name);
        out.optional("index", &self.index);
        out.optional("active", &self.active);
        out.optional("render", &self.render);
    }
}

/// The fields of mesh.removeLayer.
#[derive(Clone, Copy, Default)]
pub struct MeshRemoveLayerFields<'a> {
    pub id: &'a str,
    /// uv, color
    pub layer: &'a str,
    pub layer_id: i64,
}

impl Fields for MeshRemoveLayerFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("layer", &self.layer);
        out.field("layerID", &self.layer_id);
    }
}

/// The fields of mesh.paintColors.
#[derive(Clone, Copy, Default)]
pub struct MeshPaintColorsFields<'a> {
    pub id: &'a str,
    pub positions: Buffer<'a>,
    pub radius: f64,
    pub color: Option<Vector>,
    pub strength: Option<f64>,
    pub hardness: Option<f64>,
    /// paint, erase, smooth
    pub mode: Option<&'a str>,
    pub whole_faces: Option<bool>,
    pub mirror: Option<bool>,
    pub faces: Option<&'a [usize]>,
    pub palette_color: Option<&'a str>,
}

impl Fields for MeshPaintColorsFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("positions", &self.positions);
        out.field("radius", &self.radius);
        out.optional("color", &self.color);
        out.optional("strength", &self.strength);
        out.optional("hardness", &self.hardness);
        out.optional("mode", &self.mode);
        out.optional("wholeFaces", &self.whole_faces);
        out.optional("mirror", &self.mirror);
        out.optional("faces", &self.faces);
        out.optional("paletteColor", &self.palette_color);
    }
}

/// What mesh.paintColors returns.
#[derive(Clone, Debug)]
pub struct MeshPaintColorsResult {
    pub corners: i64,
}

impl FromJson for MeshPaintColorsResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MeshPaintColorsResult {
            corners: needed(json, "corners")?,
        })
    }
}

/// The fields of mesh.fillColors.
#[derive(Clone, Copy, Default)]
pub struct MeshFillColorsFields<'a> {
    pub id: &'a str,
    pub color: Vector,
    pub faces: Option<&'a [usize]>,
}

impl Fields for MeshFillColorsFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("color", &self.color);
        out.optional("faces", &self.faces);
    }
}

/// The fields of physics.refine.
#[derive(Clone, Copy, Default)]
pub struct PhysicsRefineFields<'a> {
    pub id: &'a str,
}

impl Fields for PhysicsRefineFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
    }
}

/// What physics.refine returns.
#[derive(Clone, Debug)]
pub struct PhysicsRefineResult {
    pub faces: i64,
}

impl FromJson for PhysicsRefineResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(PhysicsRefineResult {
            faces: needed(json, "faces")?,
        })
    }
}

/// The fields of light.add.
#[derive(Clone, Copy, Default)]
pub struct LightAddFields<'a> {
    pub id: &'a str,
    pub name: &'a str,
    /// directional, point, spot, area
    pub kind: &'a str,
    pub translation: Option<Vector>,
    pub look_at: Option<Vector>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for LightAddFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("name", &self.name);
        out.field("kind", &self.kind);
        out.optional("translation", &self.translation);
        out.optional("lookAt", &self.look_at);
        out.optional("settings", &self.settings);
    }
}

/// What light.add returns.
#[derive(Clone, Debug)]
pub struct LightAddResult {
    pub id: String,
    pub name: String,
}

impl FromJson for LightAddResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(LightAddResult {
            id: needed(json, "id")?,
            name: needed(json, "name")?,
        })
    }
}

/// The fields of light.set.
#[derive(Clone, Copy)]
pub struct LightSetFields<'a> {
    pub id: &'a str,
    pub settings: &'a dyn Fields,
}

impl Fields for LightSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("settings", &self.settings);
    }
}

/// The fields of camera.add.
#[derive(Clone, Copy, Default)]
pub struct CameraAddFields<'a> {
    pub id: &'a str,
    pub name: &'a str,
    pub translation: Option<Vector>,
    pub look_at: Option<Vector>,
    pub active: Option<bool>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for CameraAddFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("name", &self.name);
        out.optional("translation", &self.translation);
        out.optional("lookAt", &self.look_at);
        out.optional("active", &self.active);
        out.optional("settings", &self.settings);
    }
}

/// What camera.add returns.
#[derive(Clone, Debug)]
pub struct CameraAddResult {
    pub id: String,
    pub name: String,
}

impl FromJson for CameraAddResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CameraAddResult {
            id: needed(json, "id")?,
            name: needed(json, "name")?,
        })
    }
}

/// The fields of camera.set.
#[derive(Clone, Copy, Default)]
pub struct CameraSetFields<'a> {
    pub id: &'a str,
    pub active: Option<bool>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for CameraSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("active", &self.active);
        out.optional("settings", &self.settings);
    }
}

/// The fields of object.lookAt.
#[derive(Clone, Copy, Default)]
pub struct ObjectLookAtFields<'a> {
    pub id: &'a str,
    pub look_at: Vector,
}

impl Fields for ObjectLookAtFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("lookAt", &self.look_at);
    }
}

/// The fields of volume.add.
#[derive(Clone, Copy, Default)]
pub struct VolumeAddFields<'a> {
    pub id: &'a str,
    pub name: &'a str,
    /// smoke, fire, fog
    pub kind: &'a str,
    pub translation: Option<Vector>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for VolumeAddFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("name", &self.name);
        out.field("kind", &self.kind);
        out.optional("translation", &self.translation);
        out.optional("settings", &self.settings);
    }
}

/// What volume.add returns.
#[derive(Clone, Debug)]
pub struct VolumeAddResult {
    pub id: String,
    pub name: String,
}

impl FromJson for VolumeAddResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(VolumeAddResult {
            id: needed(json, "id")?,
            name: needed(json, "name")?,
        })
    }
}

/// The fields of volume.set.
#[derive(Clone, Copy, Default)]
pub struct VolumeSetFields<'a> {
    pub id: &'a str,
    /// smoke, fire, fog
    pub kind: Option<&'a str>,
    pub keep: Option<&'a [&'a str]>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for VolumeSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("kind", &self.kind);
        out.optional("keep", &self.keep);
        out.optional("settings", &self.settings);
    }
}

/// The fields of volume.emitter.
#[derive(Clone, Copy, Default)]
pub struct VolumeEmitterFields<'a> {
    pub id: &'a str,
    pub source_id: &'a str,
    pub enabled: Option<bool>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for VolumeEmitterFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("sourceID", &self.source_id);
        out.optional("enabled", &self.enabled);
        out.optional("settings", &self.settings);
    }
}

/// The fields of volume.obstacle.
#[derive(Clone, Copy, Default)]
pub struct VolumeObstacleFields<'a> {
    pub id: &'a str,
    pub source_id: &'a str,
    pub enabled: Option<bool>,
}

impl Fields for VolumeObstacleFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("sourceID", &self.source_id);
        out.optional("enabled", &self.enabled);
    }
}

/// The fields of volume.removeSource.
#[derive(Clone, Copy, Default)]
pub struct VolumeRemoveSourceFields<'a> {
    pub id: &'a str,
    pub source_id: &'a str,
}

impl Fields for VolumeRemoveSourceFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("sourceID", &self.source_id);
    }
}

/// The fields of particles.set.
#[derive(Clone, Copy, Default)]
pub struct ParticlesSetFields<'a> {
    pub id: &'a str,
    /// sparks, droplets, snow, bubbles, embers, burst
    pub starter: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for ParticlesSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("starter", &self.starter);
        out.optional("settings", &self.settings);
    }
}

/// The fields of particles.remove.
#[derive(Clone, Copy, Default)]
pub struct ParticlesRemoveFields<'a> {
    pub id: &'a str,
}

impl Fields for ParticlesRemoveFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
    }
}

/// The fields of force.add.
#[derive(Clone, Copy, Default)]
pub struct ForceAddFields<'a> {
    pub id: &'a str,
    pub name: &'a str,
    /// wind, vortex, attraction, turbulence
    pub kind: &'a str,
    pub near_id: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for ForceAddFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("name", &self.name);
        out.field("kind", &self.kind);
        out.optional("nearID", &self.near_id);
        out.optional("settings", &self.settings);
    }
}

/// What force.add returns.
#[derive(Clone, Debug)]
pub struct ForceAddResult {
    pub id: String,
}

impl FromJson for ForceAddResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ForceAddResult { id: needed(json, "id")? })
    }
}

/// The fields of force.set.
#[derive(Clone, Copy, Default)]
pub struct ForceSetFields<'a> {
    pub id: &'a str,
    /// wind, vortex, attraction, turbulence
    pub kind: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for ForceSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("kind", &self.kind);
        out.optional("settings", &self.settings);
    }
}

/// The fields of force.remove.
#[derive(Clone, Copy, Default)]
pub struct ForceRemoveFields<'a> {
    pub id: &'a str,
}

impl Fields for ForceRemoveFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
    }
}

/// The fields of shatter.break.
#[derive(Clone, Copy, Default)]
pub struct ShatterBreakFields<'a> {
    pub id: &'a str,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for ShatterBreakFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("settings", &self.settings);
    }
}

/// What shatter.break returns.
#[derive(Clone, Debug)]
pub struct ShatterBreakResult {
    pub pieces: Vec<String>,
    pub mass: f64,
    pub strength: Option<f64>,
    pub needed_strength: Option<f64>,
    pub warning: Option<String>,
}

impl FromJson for ShatterBreakResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ShatterBreakResult {
            pieces: needed(json, "pieces")?,
            mass: needed(json, "mass")?,
            strength: maybe(json, "strength")?,
            needed_strength: maybe(json, "neededStrength")?,
            warning: maybe(json, "warning")?,
        })
    }
}

/// The fields of shatter.set.
#[derive(Clone, Copy)]
pub struct ShatterSetFields<'a> {
    pub id: &'a str,
    pub settings: &'a dyn Fields,
}

impl Fields for ShatterSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("settings", &self.settings);
    }
}

/// The fields of shatter.restore.
#[derive(Clone, Copy, Default)]
pub struct ShatterRestoreFields<'a> {
    pub id: &'a str,
}

impl Fields for ShatterRestoreFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
    }
}

/// What shatter.restore returns.
#[derive(Clone, Debug)]
pub struct ShatterRestoreResult {
    pub id: String,
}

impl FromJson for ShatterRestoreResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ShatterRestoreResult { id: needed(json, "id")? })
    }
}

/// What rigs.list returns.
#[derive(Clone, Debug)]
pub struct RigsListResult {
    pub rigs: Vec<Json>,
}

impl FromJson for RigsListResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(RigsListResult {
            rigs: needed(json, "rigs")?,
        })
    }
}

/// The fields of object.attachToBone.
#[derive(Clone, Copy, Default)]
pub struct ObjectAttachToBoneFields<'a> {
    pub ids: &'a [&'a str],
    pub skeleton_id: &'a str,
    pub bone_id: &'a str,
    /// keep, bone, hand
    pub place: Option<&'a str>,
    pub clip_id: Option<&'a str>,
    pub frame: Option<i64>,
}

impl Fields for ObjectAttachToBoneFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.field("skeletonID", &self.skeleton_id);
        out.field("boneID", &self.bone_id);
        out.optional("place", &self.place);
        out.optional("clipID", &self.clip_id);
        out.optional("frame", &self.frame);
    }
}

/// What object.attachToBone returns.
#[derive(Clone, Debug)]
pub struct ObjectAttachToBoneResult {
    pub notes: Vec<String>,
}

impl FromJson for ObjectAttachToBoneResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ObjectAttachToBoneResult {
            notes: needed(json, "notes")?,
        })
    }
}

/// The fields of object.pickUp.
#[derive(Clone, Copy, Default)]
pub struct ObjectPickUpFields<'a> {
    pub ids: &'a [&'a str],
    pub skeleton_id: &'a str,
    pub bone_id: &'a str,
    /// keep, bone, hand
    pub place: Option<&'a str>,
    pub clip_id: Option<&'a str>,
    pub frame: Option<i64>,
}

impl Fields for ObjectPickUpFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.field("skeletonID", &self.skeleton_id);
        out.field("boneID", &self.bone_id);
        out.optional("place", &self.place);
        out.optional("clipID", &self.clip_id);
        out.optional("frame", &self.frame);
    }
}

/// What object.pickUp returns.
#[derive(Clone, Debug)]
pub struct ObjectPickUpResult {
    pub notes: Vec<String>,
}

impl FromJson for ObjectPickUpResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ObjectPickUpResult {
            notes: needed(json, "notes")?,
        })
    }
}

/// The fields of object.letGo.
#[derive(Clone, Copy, Default)]
pub struct ObjectLetGoFields<'a> {
    pub ids: &'a [&'a str],
    pub clip_id: Option<&'a str>,
    pub frame: Option<i64>,
}

impl Fields for ObjectLetGoFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.optional("clipID", &self.clip_id);
        out.optional("frame", &self.frame);
    }
}

/// What object.letGo returns.
#[derive(Clone, Debug)]
pub struct ObjectLetGoResult {
    pub notes: Vec<String>,
}

impl FromJson for ObjectLetGoResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ObjectLetGoResult {
            notes: needed(json, "notes")?,
        })
    }
}

/// The fields of object.detachFromBone.
#[derive(Clone, Copy, Default)]
pub struct ObjectDetachFromBoneFields<'a> {
    pub ids: &'a [&'a str],
    pub clip_id: Option<&'a str>,
    pub frame: Option<i64>,
}

impl Fields for ObjectDetachFromBoneFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.optional("clipID", &self.clip_id);
        out.optional("frame", &self.frame);
    }
}

/// What object.detachFromBone returns.
#[derive(Clone, Debug)]
pub struct ObjectDetachFromBoneResult {
    pub notes: Vec<String>,
}

impl FromJson for ObjectDetachFromBoneResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ObjectDetachFromBoneResult {
            notes: needed(json, "notes")?,
        })
    }
}

/// The fields of rig.get.
#[derive(Clone, Copy, Default)]
pub struct RigGetFields<'a> {
    pub skeleton_id: &'a str,
}

impl Fields for RigGetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
    }
}

/// What rig.get returns.
#[derive(Clone, Debug)]
pub struct RigGetResult {
    pub name: String,
    pub bones: Vec<Json>,
    pub groups: Vec<Json>,
    pub poses: Vec<Json>,
    pub ik: Vec<Json>,
    pub shapes: Vec<Json>,
}

impl FromJson for RigGetResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(RigGetResult {
            name: needed(json, "name")?,
            bones: needed(json, "bones")?,
            groups: needed(json, "groups")?,
            poses: needed(json, "poses")?,
            ik: needed(json, "ik")?,
            shapes: needed(json, "shapes")?,
        })
    }
}

/// The fields of rig.remove.
#[derive(Clone, Copy, Default)]
pub struct RigRemoveFields<'a> {
    pub skeleton_id: &'a str,
}

impl Fields for RigRemoveFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
    }
}

/// The fields of rig.lockBone.
#[derive(Clone, Copy, Default)]
pub struct RigLockBoneFields<'a> {
    pub skeleton_id: &'a str,
    pub bone_id: &'a str,
    pub locked: bool,
}

impl Fields for RigLockBoneFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.field("boneID", &self.bone_id);
        out.field("locked", &self.locked);
    }
}

/// The fields of rig.getWeights.
#[derive(Clone, Copy, Default)]
pub struct RigGetWeightsFields<'a> {
    pub id: &'a str,
}

impl Fields for RigGetWeightsFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
    }
}

/// What rig.getWeights returns.
#[derive(Clone, Debug)]
pub struct RigGetWeightsResult {
    pub skeleton_id: String,
    pub bones: Vec<String>,
    pub joints: Vec<u32>,
    pub weights: Vec<f32>,
    pub more_joints: Option<Vec<u32>>,
    pub more_weights: Option<Vec<f32>>,
}

impl FromJson for RigGetWeightsResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(RigGetWeightsResult {
            skeleton_id: needed(json, "skeletonID")?,
            bones: needed(json, "bones")?,
            joints: needed(json, "joints")?,
            weights: needed(json, "weights")?,
            more_joints: maybe(json, "moreJoints")?,
            more_weights: maybe(json, "moreWeights")?,
        })
    }
}

/// The fields of rig.setWeights.
#[derive(Clone, Copy, Default)]
pub struct RigSetWeightsFields<'a> {
    pub id: &'a str,
    pub skeleton_id: &'a str,
    pub bones: &'a [&'a str],
    pub joints: &'a [u32],
    pub weights: &'a [f32],
    pub more_joints: Option<&'a [u32]>,
    pub more_weights: Option<&'a [f32]>,
    pub indices: Option<&'a [u32]>,
}

impl Fields for RigSetWeightsFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("skeletonID", &self.skeleton_id);
        out.field("bones", &self.bones);
        out.field("joints", &self.joints);
        out.field("weights", &self.weights);
        out.optional("moreJoints", &self.more_joints);
        out.optional("moreWeights", &self.more_weights);
        out.optional("indices", &self.indices);
    }
}

/// What rig.setWeights returns.
#[derive(Clone, Debug)]
pub struct RigSetWeightsResult {
    pub changed: i64,
}

impl FromJson for RigSetWeightsResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(RigSetWeightsResult {
            changed: needed(json, "changed")?,
        })
    }
}

/// The fields of rig.reduceBones.
#[derive(Clone, Copy, Default)]
pub struct RigReduceBonesFields<'a> {
    pub skeleton_id: &'a str,
    pub bones: &'a [&'a str],
    pub count: Option<i64>,
}

impl Fields for RigReduceBonesFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.field("bones", &self.bones);
        out.optional("count", &self.count);
    }
}

/// What rig.reduceBones returns.
#[derive(Clone, Debug)]
pub struct RigReduceBonesResult {
    pub before: i64,
    pub after: i64,
    pub points: i64,
    pub removed: Vec<Json>,
    pub shift: Option<Json>,
    pub notes: Vec<String>,
    pub summary: String,
}

impl FromJson for RigReduceBonesResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(RigReduceBonesResult {
            before: needed(json, "before")?,
            after: needed(json, "after")?,
            points: needed(json, "points")?,
            removed: needed(json, "removed")?,
            shift: maybe(json, "shift")?,
            notes: needed(json, "notes")?,
            summary: needed(json, "summary")?,
        })
    }
}

/// The fields of rig.parentBone.
#[derive(Clone, Copy, Default)]
pub struct RigParentBoneFields<'a> {
    pub skeleton_id: &'a str,
    pub bone_id: &'a str,
    pub parent_bone_id: Option<&'a str>,
}

impl Fields for RigParentBoneFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.field("boneID", &self.bone_id);
        out.optional("parentBoneID", &self.parent_bone_id);
    }
}

/// The fields of rig.mirrorBone.
#[derive(Clone, Copy, Default)]
pub struct RigMirrorBoneFields<'a> {
    pub skeleton_id: &'a str,
    pub bone_id: &'a str,
}

impl Fields for RigMirrorBoneFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.field("boneID", &self.bone_id);
    }
}

/// What rig.mirrorBone returns.
#[derive(Clone, Debug)]
pub struct RigMirrorBoneResult {
    pub bones: Vec<Json>,
}

impl FromJson for RigMirrorBoneResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(RigMirrorBoneResult {
            bones: needed(json, "bones")?,
        })
    }
}

/// The fields of rig.group.
#[derive(Clone, Copy, Default)]
pub struct RigGroupFields<'a> {
    pub skeleton_id: &'a str,
    /// add, update, remove, ready, colors, showAll
    pub operation: Option<&'a str>,
    pub group_id: Option<&'a str>,
    pub name: Option<&'a str>,
    pub bones: Option<&'a [&'a str]>,
    /// blue, teal, violet, yellow, red, gray, none
    pub group_color: Option<&'a str>,
    pub visible: Option<bool>,
}

impl Fields for RigGroupFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.optional("operation", &self.operation);
        out.optional("groupID", &self.group_id);
        out.optional("name", &self.name);
        out.optional("bones", &self.bones);
        out.optional("groupColor", &self.group_color);
        out.optional("visible", &self.visible);
    }
}

/// What rig.group returns.
#[derive(Clone, Debug)]
pub struct RigGroupResult {
    pub groups: Vec<Json>,
}

impl FromJson for RigGroupResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(RigGroupResult {
            groups: needed(json, "groups")?,
        })
    }
}

/// The fields of rig.removePose.
#[derive(Clone, Copy, Default)]
pub struct RigRemovePoseFields<'a> {
    pub skeleton_id: &'a str,
    pub pose_id: &'a str,
}

impl Fields for RigRemovePoseFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.field("poseID", &self.pose_id);
    }
}

/// The fields of rig.matchIK.
#[derive(Clone, Copy, Default)]
pub struct RigMatchIkFields<'a> {
    pub skeleton_id: &'a str,
    pub ik_id: &'a str,
    pub value: Option<f64>,
}

impl Fields for RigMatchIkFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.field("ikID", &self.ik_id);
        out.optional("value", &self.value);
    }
}

/// The fields of rig.removeIK.
#[derive(Clone, Copy, Default)]
pub struct RigRemoveIkFields<'a> {
    pub skeleton_id: &'a str,
    pub ik_id: &'a str,
}

impl Fields for RigRemoveIkFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.field("ikID", &self.ik_id);
    }
}

/// The fields of rig.driveShape.
#[derive(Clone, Copy, Default)]
pub struct RigDriveShapeFields<'a> {
    pub skeleton_id: &'a str,
    pub id: &'a str,
    pub shape_key_id: &'a str,
    pub bone_id: Option<&'a str>,
    pub rotation: Option<Quaternion>,
    pub falloff_degrees: Option<f64>,
    pub value: Option<f64>,
    pub enabled: Option<bool>,
}

impl Fields for RigDriveShapeFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.field("id", &self.id);
        out.field("shapeKeyID", &self.shape_key_id);
        out.optional("boneID", &self.bone_id);
        out.optional("rotation", &self.rotation);
        out.optional("falloffDegrees", &self.falloff_degrees);
        out.optional("value", &self.value);
        out.optional("enabled", &self.enabled);
    }
}

/// The fields of character.add.
#[derive(Clone, Copy, Default)]
pub struct CharacterAddFields<'a> {
    pub id: &'a str,
    pub skeleton_id: &'a str,
    pub name: &'a str,
    /// hero, tall, small, stocky, realistic
    pub build: Option<&'a str>,
    pub height: Option<f64>,
    pub head: Option<f64>,
    pub legs: Option<f64>,
    pub width: Option<f64>,
    /// lowPoly, medium, high, highest
    pub detail: Option<&'a str>,
    /// natural, anime
    pub face_style: Option<&'a str>,
    pub skin: Option<Color>,
    pub hair: Option<Color>,
    pub top: Option<Color>,
    pub bottom: Option<Color>,
    pub shoes: Option<Color>,
    pub eyes: Option<Color>,
    pub lips: Option<Color>,
    pub belt: Option<Color>,
    pub eye_whites: Option<Color>,
    pub pupils: Option<Color>,
    pub brows: Option<Color>,
    pub mouth: Option<Color>,
    pub nails: Option<Color>,
    /// full, simple
    pub hands: Option<&'a str>,
    pub hand_size: Option<f64>,
    pub finger_length: Option<f64>,
    pub finger_thickness: Option<f64>,
    pub knuckles: Option<f64>,
    pub nail_length: Option<f64>,
    pub expressions: Option<bool>,
    pub blinks: Option<bool>,
    pub translation: Option<Vector>,
    pub turn_degrees: Option<f64>,
    pub moves: Option<&'a [&'a str]>,
    /// natural, bouncy, heavy
    pub style: Option<&'a str>,
    pub speed: Option<f64>,
    pub fps: Option<i64>,
}

impl Fields for CharacterAddFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("skeletonID", &self.skeleton_id);
        out.field("name", &self.name);
        out.optional("build", &self.build);
        out.optional("height", &self.height);
        out.optional("head", &self.head);
        out.optional("legs", &self.legs);
        out.optional("width", &self.width);
        out.optional("detail", &self.detail);
        out.optional("faceStyle", &self.face_style);
        out.optional("skin", &self.skin);
        out.optional("hair", &self.hair);
        out.optional("top", &self.top);
        out.optional("bottom", &self.bottom);
        out.optional("shoes", &self.shoes);
        out.optional("eyes", &self.eyes);
        out.optional("lips", &self.lips);
        out.optional("belt", &self.belt);
        out.optional("eyeWhites", &self.eye_whites);
        out.optional("pupils", &self.pupils);
        out.optional("brows", &self.brows);
        out.optional("mouth", &self.mouth);
        out.optional("nails", &self.nails);
        out.optional("hands", &self.hands);
        out.optional("handSize", &self.hand_size);
        out.optional("fingerLength", &self.finger_length);
        out.optional("fingerThickness", &self.finger_thickness);
        out.optional("knuckles", &self.knuckles);
        out.optional("nailLength", &self.nail_length);
        out.optional("expressions", &self.expressions);
        out.optional("blinks", &self.blinks);
        out.optional("translation", &self.translation);
        out.optional("turnDegrees", &self.turn_degrees);
        out.optional("moves", &self.moves);
        out.optional("style", &self.style);
        out.optional("speed", &self.speed);
        out.optional("fps", &self.fps);
    }
}

/// What character.add returns.
#[derive(Clone, Debug)]
pub struct CharacterAddResult {
    pub id: String,
    pub name: String,
    pub skeleton_id: String,
    pub clips: Vec<Json>,
    pub expressions: Vec<String>,
    pub grip: Option<Json>,
    pub gun_grip: Option<Vec<Json>>,
}

impl FromJson for CharacterAddResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CharacterAddResult {
            id: needed(json, "id")?,
            name: needed(json, "name")?,
            skeleton_id: needed(json, "skeletonID")?,
            clips: needed(json, "clips")?,
            expressions: needed(json, "expressions")?,
            grip: maybe(json, "grip")?,
            gun_grip: maybe(json, "gunGrip")?,
        })
    }
}

/// The fields of character.hair.
#[derive(Clone, Copy, Default)]
pub struct CharacterHairFields<'a> {
    pub id: &'a str,
    pub skeleton_id: &'a str,
    pub style: Option<&'a str>,
    /// locks, cards, strands
    pub finish: Option<&'a str>,
    pub length: Option<f64>,
    pub volume: Option<f64>,
    pub parting: Option<f64>,
    pub curl: Option<f64>,
    pub mess: Option<f64>,
    pub density: Option<f64>,
    pub seed: Option<i64>,
    pub color: Option<Color>,
    pub layers: Option<&'a [Json]>,
    pub picture: Option<&'a dyn Fields>,
    pub swing: Option<f64>,
    pub stiffness: Option<f64>,
    pub over_eyes: Option<f64>,
    pub shine_height: Option<f64>,
    pub shine_strength: Option<f64>,
    pub darkness: Option<f64>,
    pub ribbon_color: Option<Color>,
}

impl Fields for CharacterHairFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("skeletonID", &self.skeleton_id);
        out.optional("style", &self.style);
        out.optional("finish", &self.finish);
        out.optional("length", &self.length);
        out.optional("volume", &self.volume);
        out.optional("parting", &self.parting);
        out.optional("curl", &self.curl);
        out.optional("mess", &self.mess);
        out.optional("density", &self.density);
        out.optional("seed", &self.seed);
        out.optional("color", &self.color);
        out.optional("layers", &self.layers);
        out.optional("picture", &self.picture);
        out.optional("swing", &self.swing);
        out.optional("stiffness", &self.stiffness);
        out.optional("overEyes", &self.over_eyes);
        out.optional("shineHeight", &self.shine_height);
        out.optional("shineStrength", &self.shine_strength);
        out.optional("darkness", &self.darkness);
        out.optional("ribbonColor", &self.ribbon_color);
    }
}

/// What character.hair returns.
#[derive(Clone, Debug)]
pub struct CharacterHairResult {
    pub id: String,
    pub triangles: i64,
    pub layers: Option<Vec<Json>>,
    pub swing: Option<f64>,
    pub stiffness: Option<f64>,
    pub over_eyes: Option<f64>,
    pub shine_height: Option<f64>,
    pub shine_strength: Option<f64>,
    pub darkness: Option<f64>,
}

impl FromJson for CharacterHairResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CharacterHairResult {
            id: needed(json, "id")?,
            triangles: needed(json, "triangles")?,
            layers: maybe(json, "layers")?,
            swing: maybe(json, "swing")?,
            stiffness: maybe(json, "stiffness")?,
            over_eyes: maybe(json, "overEyes")?,
            shine_height: maybe(json, "shineHeight")?,
            shine_strength: maybe(json, "shineStrength")?,
            darkness: maybe(json, "darkness")?,
        })
    }
}

/// The fields of character.face.
#[derive(Clone, Copy, Default)]
pub struct CharacterFaceFields<'a> {
    pub id: &'a str,
    /// classic, fighter, gentle, resolute, defiant, atelier
    pub preset: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
    /// calm, smirk, fierce
    pub look: Option<&'a str>,
    pub amount: Option<f64>,
    pub reset: Option<bool>,
}

impl Fields for CharacterFaceFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("preset", &self.preset);
        out.optional("settings", &self.settings);
        out.optional("look", &self.look);
        out.optional("amount", &self.amount);
        out.optional("reset", &self.reset);
    }
}

/// What character.face returns.
#[derive(Clone, Debug)]
pub struct CharacterFaceResult {
    pub id: String,
    pub look: String,
    pub settings: Json,
}

impl FromJson for CharacterFaceResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CharacterFaceResult {
            id: needed(json, "id")?,
            look: needed(json, "look")?,
            settings: needed(json, "settings")?,
        })
    }
}

/// The fields of character.blink.
#[derive(Clone, Copy, Default)]
pub struct CharacterBlinkFields<'a> {
    pub id: &'a str,
    pub enabled: Option<bool>,
}

impl Fields for CharacterBlinkFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("enabled", &self.enabled);
    }
}

/// What character.blink returns.
#[derive(Clone, Debug)]
pub struct CharacterBlinkResult {
    pub id: String,
    pub enabled: bool,
}

impl FromJson for CharacterBlinkResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CharacterBlinkResult {
            id: needed(json, "id")?,
            enabled: needed(json, "enabled")?,
        })
    }
}

/// The fields of character.ruffle.
#[derive(Clone, Copy, Default)]
pub struct CharacterRuffleFields<'a> {
    pub id: &'a str,
    pub skeleton_id: &'a str,
    /// waist, neck, sleeves, wrists
    pub place: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for CharacterRuffleFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("skeletonID", &self.skeleton_id);
        out.optional("place", &self.place);
        out.optional("settings", &self.settings);
    }
}

/// What character.ruffle returns.
#[derive(Clone, Debug)]
pub struct CharacterRuffleResult {
    pub id: String,
    pub triangles: i64,
}

impl FromJson for CharacterRuffleResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CharacterRuffleResult {
            id: needed(json, "id")?,
            triangles: needed(json, "triangles")?,
        })
    }
}

/// The fields of character.hands.
#[derive(Clone, Copy, Default)]
pub struct CharacterHandsFields<'a> {
    pub skeleton_id: &'a str,
    /// left, right, both
    pub side: Option<&'a str>,
    /// rest, relaxed, open, fist, point, hip, hold, pinch
    pub pose: Option<&'a str>,
    /// rest, relaxed, open, fist, point, hip, hold, pinch
    pub toward: Option<&'a str>,
    pub amount: Option<f64>,
    pub curl: Option<f64>,
    pub spread: Option<f64>,
    pub thumb: Option<f64>,
    pub grip_id: Option<&'a str>,
    /// auto, around, pinch, between
    pub grasp: Option<&'a str>,
    pub wrist: Option<bool>,
    pub clip_id: Option<&'a str>,
    pub frame: Option<i64>,
}

impl Fields for CharacterHandsFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.optional("side", &self.side);
        out.optional("pose", &self.pose);
        out.optional("toward", &self.toward);
        out.optional("amount", &self.amount);
        out.optional("curl", &self.curl);
        out.optional("spread", &self.spread);
        out.optional("thumb", &self.thumb);
        out.optional("gripID", &self.grip_id);
        out.optional("grasp", &self.grasp);
        out.optional("wrist", &self.wrist);
        out.optional("clipID", &self.clip_id);
        out.optional("frame", &self.frame);
    }
}

/// What character.hands returns.
#[derive(Clone, Debug)]
pub struct CharacterHandsResult {
    pub touching: Vec<Json>,
    pub clips: Vec<String>,
    pub notes: Vec<String>,
}

impl FromJson for CharacterHandsResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CharacterHandsResult {
            touching: needed(json, "touching")?,
            clips: needed(json, "clips")?,
            notes: needed(json, "notes")?,
        })
    }
}

/// The fields of character.dress.
#[derive(Clone, Copy, Default)]
pub struct CharacterDressFields<'a> {
    pub skeleton_id: &'a str,
    /// everyday, explorer, rider, winter
    pub outfit: Option<&'a str>,
    pub pieces: Option<&'a [&'a str]>,
    pub take_off: Option<&'a [&'a str]>,
    pub looseness: Option<f64>,
    pub length: Option<f64>,
    pub sleeves: Option<f64>,
    /// soft, heeled
    pub boot_shape: Option<&'a str>,
    /// plain, blouse
    pub shirt_shape: Option<&'a str>,
    pub color: Option<Color>,
    pub trim: Option<Color>,
    pub triangles: Option<i64>,
    pub replace: Option<bool>,
}

impl Fields for CharacterDressFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.optional("outfit", &self.outfit);
        out.optional("pieces", &self.pieces);
        out.optional("takeOff", &self.take_off);
        out.optional("looseness", &self.looseness);
        out.optional("length", &self.length);
        out.optional("sleeves", &self.sleeves);
        out.optional("bootShape", &self.boot_shape);
        out.optional("shirtShape", &self.shirt_shape);
        out.optional("color", &self.color);
        out.optional("trim", &self.trim);
        out.optional("triangles", &self.triangles);
        out.optional("replace", &self.replace);
    }
}

/// What character.dress returns.
#[derive(Clone, Debug)]
pub struct CharacterDressResult {
    pub pieces: Vec<Json>,
    pub triangles: i64,
}

impl FromJson for CharacterDressResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CharacterDressResult {
            pieces: needed(json, "pieces")?,
            triangles: needed(json, "triangles")?,
        })
    }
}

/// The fields of character.strap.
#[derive(Clone, Copy, Default)]
pub struct CharacterStrapFields<'a> {
    pub skeleton_id: &'a str,
    pub id: Option<&'a str>,
    /// corset, shoulders, belt, thigh, cuffs, bracers, boots
    pub strap_set: Option<&'a str>,
    pub strap: Option<&'a dyn Fields>,
    pub remove: Option<bool>,
}

impl Fields for CharacterStrapFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.optional("id", &self.id);
        out.optional("strapSet", &self.strap_set);
        out.optional("strap", &self.strap);
        out.optional("remove", &self.remove);
    }
}

/// What character.strap returns.
#[derive(Clone, Debug)]
pub struct CharacterStrapResult {
    pub straps: Vec<Json>,
    pub triangles: i64,
}

impl FromJson for CharacterStrapResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CharacterStrapResult {
            straps: needed(json, "straps")?,
            triangles: needed(json, "triangles")?,
        })
    }
}

/// The fields of character.moves.
#[derive(Clone, Copy, Default)]
pub struct CharacterMovesFields<'a> {
    pub skeleton_id: &'a str,
    pub name: Option<&'a str>,
    pub moves: Option<&'a [&'a str]>,
    /// natural, bouncy, heavy
    pub style: Option<&'a str>,
    pub speed: Option<f64>,
    pub fps: Option<i64>,
    pub replace: Option<bool>,
}

impl Fields for CharacterMovesFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.optional("name", &self.name);
        out.optional("moves", &self.moves);
        out.optional("style", &self.style);
        out.optional("speed", &self.speed);
        out.optional("fps", &self.fps);
        out.optional("replace", &self.replace);
    }
}

/// What character.moves returns.
#[derive(Clone, Debug)]
pub struct CharacterMovesResult {
    pub clips: Vec<Json>,
    pub grip: Option<Json>,
    pub gun_grip: Option<Vec<Json>>,
}

impl FromJson for CharacterMovesResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CharacterMovesResult {
            clips: needed(json, "clips")?,
            grip: maybe(json, "grip")?,
            gun_grip: maybe(json, "gunGrip")?,
        })
    }
}

/// The fields of character.gun.
#[derive(Clone, Copy, Default)]
pub struct CharacterGunFields<'a> {
    pub skeleton_id: &'a str,
    pub ids: &'a [&'a str],
    /// rifle, pistol
    pub gun: &'a str,
    pub moves: Option<&'a [&'a str]>,
    /// natural, bouncy, heavy
    pub style: Option<&'a str>,
    pub speed: Option<f64>,
    pub fps: Option<i64>,
    pub replace: Option<bool>,
}

impl Fields for CharacterGunFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.field("ids", &self.ids);
        out.field("gun", &self.gun);
        out.optional("moves", &self.moves);
        out.optional("style", &self.style);
        out.optional("speed", &self.speed);
        out.optional("fps", &self.fps);
        out.optional("replace", &self.replace);
    }
}

/// What character.gun returns.
#[derive(Clone, Debug)]
pub struct CharacterGunResult {
    pub gun_id: String,
    pub bolt_id: String,
    pub magazine_id: String,
    pub is_new: bool,
    pub hidden: Vec<String>,
    pub clips: Vec<Json>,
}

impl FromJson for CharacterGunResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CharacterGunResult {
            gun_id: needed(json, "gunID")?,
            bolt_id: needed(json, "boltID")?,
            magazine_id: needed(json, "magazineID")?,
            is_new: needed(json, "isNew")?,
            hidden: needed(json, "hidden")?,
            clips: needed(json, "clips")?,
        })
    }
}

/// The fields of animal.add.
#[derive(Clone, Copy, Default)]
pub struct AnimalAddFields<'a> {
    pub id: &'a str,
    pub skeleton_id: &'a str,
    pub name: &'a str,
    /// dog, horse, deer
    pub animal: Option<&'a str>,
    pub height: Option<f64>,
    pub length: Option<f64>,
    pub legs: Option<f64>,
    pub neck: Option<f64>,
    pub neck_angle: Option<f64>,
    pub head: Option<f64>,
    pub head_angle: Option<f64>,
    pub snout: Option<f64>,
    pub ears: Option<f64>,
    pub tail: Option<f64>,
    pub tail_width: Option<f64>,
    pub tail_angle: Option<f64>,
    pub width: Option<f64>,
    pub cannon: Option<f64>,
    pub hooves: Option<bool>,
    pub mane: Option<bool>,
    pub antlers: Option<bool>,
    pub coat: Option<Color>,
    pub belly: Option<Color>,
    pub hair: Option<Color>,
    pub feet: Option<Color>,
    pub nose: Option<Color>,
    pub eyes: Option<Color>,
    pub ear_fur: Option<Color>,
    pub horn: Option<Color>,
    pub translation: Option<Vector>,
    pub turn_degrees: Option<f64>,
    pub moves: Option<&'a [&'a str]>,
    pub speed: Option<f64>,
    pub fps: Option<i64>,
}

impl Fields for AnimalAddFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("skeletonID", &self.skeleton_id);
        out.field("name", &self.name);
        out.optional("animal", &self.animal);
        out.optional("height", &self.height);
        out.optional("length", &self.length);
        out.optional("legs", &self.legs);
        out.optional("neck", &self.neck);
        out.optional("neckAngle", &self.neck_angle);
        out.optional("head", &self.head);
        out.optional("headAngle", &self.head_angle);
        out.optional("snout", &self.snout);
        out.optional("ears", &self.ears);
        out.optional("tail", &self.tail);
        out.optional("tailWidth", &self.tail_width);
        out.optional("tailAngle", &self.tail_angle);
        out.optional("width", &self.width);
        out.optional("cannon", &self.cannon);
        out.optional("hooves", &self.hooves);
        out.optional("mane", &self.mane);
        out.optional("antlers", &self.antlers);
        out.optional("coat", &self.coat);
        out.optional("belly", &self.belly);
        out.optional("hair", &self.hair);
        out.optional("feet", &self.feet);
        out.optional("nose", &self.nose);
        out.optional("eyes", &self.eyes);
        out.optional("earFur", &self.ear_fur);
        out.optional("horn", &self.horn);
        out.optional("translation", &self.translation);
        out.optional("turnDegrees", &self.turn_degrees);
        out.optional("moves", &self.moves);
        out.optional("speed", &self.speed);
        out.optional("fps", &self.fps);
    }
}

/// What animal.add returns.
#[derive(Clone, Debug)]
pub struct AnimalAddResult {
    pub id: String,
    pub name: String,
    pub skeleton_id: String,
    pub clips: Vec<Json>,
}

impl FromJson for AnimalAddResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(AnimalAddResult {
            id: needed(json, "id")?,
            name: needed(json, "name")?,
            skeleton_id: needed(json, "skeletonID")?,
            clips: needed(json, "clips")?,
        })
    }
}

/// The fields of animal.shape.
#[derive(Clone, Copy, Default)]
pub struct AnimalShapeFields<'a> {
    pub id: &'a str,
    /// dog, horse, deer
    pub animal: Option<&'a str>,
    pub height: Option<f64>,
    pub length: Option<f64>,
    pub legs: Option<f64>,
    pub neck: Option<f64>,
    pub neck_angle: Option<f64>,
    pub head: Option<f64>,
    pub head_angle: Option<f64>,
    pub snout: Option<f64>,
    pub ears: Option<f64>,
    pub tail: Option<f64>,
    pub tail_width: Option<f64>,
    pub tail_angle: Option<f64>,
    pub width: Option<f64>,
    pub cannon: Option<f64>,
    pub hooves: Option<bool>,
    pub mane: Option<bool>,
    pub antlers: Option<bool>,
    pub coat: Option<Color>,
    pub belly: Option<Color>,
    pub hair: Option<Color>,
    pub feet: Option<Color>,
    pub nose: Option<Color>,
    pub eyes: Option<Color>,
    pub ear_fur: Option<Color>,
    pub horn: Option<Color>,
}

impl Fields for AnimalShapeFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("animal", &self.animal);
        out.optional("height", &self.height);
        out.optional("length", &self.length);
        out.optional("legs", &self.legs);
        out.optional("neck", &self.neck);
        out.optional("neckAngle", &self.neck_angle);
        out.optional("head", &self.head);
        out.optional("headAngle", &self.head_angle);
        out.optional("snout", &self.snout);
        out.optional("ears", &self.ears);
        out.optional("tail", &self.tail);
        out.optional("tailWidth", &self.tail_width);
        out.optional("tailAngle", &self.tail_angle);
        out.optional("width", &self.width);
        out.optional("cannon", &self.cannon);
        out.optional("hooves", &self.hooves);
        out.optional("mane", &self.mane);
        out.optional("antlers", &self.antlers);
        out.optional("coat", &self.coat);
        out.optional("belly", &self.belly);
        out.optional("hair", &self.hair);
        out.optional("feet", &self.feet);
        out.optional("nose", &self.nose);
        out.optional("eyes", &self.eyes);
        out.optional("earFur", &self.ear_fur);
        out.optional("horn", &self.horn);
    }
}

/// What animal.shape returns.
#[derive(Clone, Debug)]
pub struct AnimalShapeResult {
    pub id: String,
}

impl FromJson for AnimalShapeResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(AnimalShapeResult { id: needed(json, "id")? })
    }
}

/// The fields of animal.moves.
#[derive(Clone, Copy, Default)]
pub struct AnimalMovesFields<'a> {
    pub skeleton_id: &'a str,
    pub name: Option<&'a str>,
    pub moves: Option<&'a [&'a str]>,
    pub speed: Option<f64>,
    pub fps: Option<i64>,
    pub replace: Option<bool>,
}

impl Fields for AnimalMovesFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.optional("name", &self.name);
        out.optional("moves", &self.moves);
        out.optional("speed", &self.speed);
        out.optional("fps", &self.fps);
        out.optional("replace", &self.replace);
    }
}

/// What animal.moves returns.
#[derive(Clone, Debug)]
pub struct AnimalMovesResult {
    pub clips: Vec<Json>,
}

impl FromJson for AnimalMovesResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(AnimalMovesResult {
            clips: needed(json, "clips")?,
        })
    }
}

/// The fields of motion.check.
#[derive(Clone, Copy, Default)]
pub struct MotionCheckFields<'a> {
    pub skeleton_id: &'a str,
    pub clip_id: Option<&'a str>,
    pub speed: Option<f64>,
}

impl Fields for MotionCheckFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.optional("clipID", &self.clip_id);
        out.optional("speed", &self.speed);
    }
}

/// What motion.check returns.
#[derive(Clone, Debug)]
pub struct MotionCheckResult {
    pub clips: Vec<Json>,
}

impl FromJson for MotionCheckResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MotionCheckResult {
            clips: needed(json, "clips")?,
        })
    }
}

/// The fields of motion.transfer.
#[derive(Clone, Copy, Default)]
pub struct MotionTransferFields<'a> {
    pub skeleton_id: &'a str,
    pub source_skeleton_id: &'a str,
    pub clip_id: &'a str,
    pub name: Option<&'a str>,
    /// natural, recorded
    pub tempo: Option<&'a str>,
    /// keep, onTheSpot, overGround
    pub travel: Option<&'a str>,
    pub faces_forward: Option<bool>,
    pub plant_feet: Option<bool>,
    pub loops: Option<bool>,
    pub start_frame: Option<i64>,
    pub end_frame: Option<i64>,
    pub fps: Option<i64>,
    pub bones: Option<&'a [&'a str]>,
    pub source_bones: Option<&'a [&'a str]>,
    pub still_bones: Option<&'a [&'a str]>,
    pub replace: Option<bool>,
}

impl Fields for MotionTransferFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("skeletonID", &self.skeleton_id);
        out.field("sourceSkeletonID", &self.source_skeleton_id);
        out.field("clipID", &self.clip_id);
        out.optional("name", &self.name);
        out.optional("tempo", &self.tempo);
        out.optional("travel", &self.travel);
        out.optional("facesForward", &self.faces_forward);
        out.optional("plantFeet", &self.plant_feet);
        out.optional("loops", &self.loops);
        out.optional("startFrame", &self.start_frame);
        out.optional("endFrame", &self.end_frame);
        out.optional("fps", &self.fps);
        out.optional("bones", &self.bones);
        out.optional("sourceBones", &self.source_bones);
        out.optional("stillBones", &self.still_bones);
        out.optional("replace", &self.replace);
    }
}

/// What motion.transfer returns.
#[derive(Clone, Debug)]
pub struct MotionTransferResult {
    pub clip_id: String,
    pub name: String,
    pub frames: i64,
    pub fps: i64,
    pub loops: bool,
    pub speed: f64,
    pub feet_planted: bool,
    pub matches: Vec<Json>,
    pub findings: Vec<String>,
    pub notes: Vec<String>,
}

impl FromJson for MotionTransferResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MotionTransferResult {
            clip_id: needed(json, "clipID")?,
            name: needed(json, "name")?,
            frames: needed(json, "frames")?,
            fps: needed(json, "fps")?,
            loops: needed(json, "loops")?,
            speed: needed(json, "speed")?,
            feet_planted: needed(json, "feetPlanted")?,
            matches: needed(json, "matches")?,
            findings: needed(json, "findings")?,
            notes: needed(json, "notes")?,
        })
    }
}

/// The fields of key.move.
#[derive(Clone, Copy, Default)]
pub struct KeyMoveFields<'a> {
    pub frames: Option<f64>,
    pub value: Option<f64>,
    pub axes: Option<&'a [usize]>,
    pub clip_id: Option<&'a str>,
    pub owner_id: Option<&'a str>,
    pub curves: Option<&'a [&'a str]>,
    pub keys: Option<&'a [&'a str]>,
    pub from_frame: Option<f64>,
    pub to_frame: Option<f64>,
}

impl Fields for KeyMoveFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("frames", &self.frames);
        out.optional("value", &self.value);
        out.optional("axes", &self.axes);
        out.optional("clipID", &self.clip_id);
        out.optional("ownerID", &self.owner_id);
        out.optional("curves", &self.curves);
        out.optional("keys", &self.keys);
        out.optional("fromFrame", &self.from_frame);
        out.optional("toFrame", &self.to_frame);
    }
}

/// The fields of key.scale.
#[derive(Clone, Copy, Default)]
pub struct KeyScaleFields<'a> {
    pub pivot_frame: f64,
    pub factor: f64,
    pub clip_id: Option<&'a str>,
    pub owner_id: Option<&'a str>,
    pub curves: Option<&'a [&'a str]>,
    pub keys: Option<&'a [&'a str]>,
    pub from_frame: Option<f64>,
    pub to_frame: Option<f64>,
}

impl Fields for KeyScaleFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("pivotFrame", &self.pivot_frame);
        out.field("factor", &self.factor);
        out.optional("clipID", &self.clip_id);
        out.optional("ownerID", &self.owner_id);
        out.optional("curves", &self.curves);
        out.optional("keys", &self.keys);
        out.optional("fromFrame", &self.from_frame);
        out.optional("toFrame", &self.to_frame);
    }
}

/// The fields of key.handle.
#[derive(Clone, Copy, Default)]
pub struct KeyHandleFields<'a> {
    /// incoming, outgoing
    pub side: &'a str,
    pub slope: f64,
    pub axis: Option<i64>,
    pub weight: Option<f64>,
    pub aligned: Option<bool>,
    pub clip_id: Option<&'a str>,
    pub owner_id: Option<&'a str>,
    pub curves: Option<&'a [&'a str]>,
    pub keys: Option<&'a [&'a str]>,
    pub from_frame: Option<f64>,
    pub to_frame: Option<f64>,
}

impl Fields for KeyHandleFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("side", &self.side);
        out.field("slope", &self.slope);
        out.optional("axis", &self.axis);
        out.optional("weight", &self.weight);
        out.optional("aligned", &self.aligned);
        out.optional("clipID", &self.clip_id);
        out.optional("ownerID", &self.owner_id);
        out.optional("curves", &self.curves);
        out.optional("keys", &self.keys);
        out.optional("fromFrame", &self.from_frame);
        out.optional("toFrame", &self.to_frame);
    }
}

/// The fields of key.remove.
#[derive(Clone, Copy, Default)]
pub struct KeyRemoveFields<'a> {
    pub clip_id: Option<&'a str>,
    pub owner_id: Option<&'a str>,
    pub curves: Option<&'a [&'a str]>,
    pub keys: Option<&'a [&'a str]>,
    pub from_frame: Option<f64>,
    pub to_frame: Option<f64>,
}

impl Fields for KeyRemoveFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("clipID", &self.clip_id);
        out.optional("ownerID", &self.owner_id);
        out.optional("curves", &self.curves);
        out.optional("keys", &self.keys);
        out.optional("fromFrame", &self.from_frame);
        out.optional("toFrame", &self.to_frame);
    }
}

/// The fields of curve.edit.
#[derive(Clone, Copy, Default)]
pub struct CurveEditFields<'a> {
    pub operation: &'a str,
    pub clip_id: Option<&'a str>,
    pub owner_id: Option<&'a str>,
    pub curves: Option<&'a [&'a str]>,
    pub keys: Option<&'a [&'a str]>,
    pub from_frame: Option<f64>,
    pub to_frame: Option<f64>,
    pub frame: Option<f64>,
    pub value: Option<f64>,
    pub vector: Option<Vector>,
    pub channel: Option<&'a str>,
    pub bone_id: Option<&'a str>,
    pub element_id: Option<&'a str>,
    pub key: Option<&'a str>,
    /// step, linear, cubicHermite
    pub interpolation: Option<&'a str>,
    /// none, sine, cubic, back, bounce, elastic
    pub ease: Option<&'a str>,
    /// easeIn, easeOut, easeInOut
    pub direction: Option<&'a str>,
    pub frames: Option<f64>,
    pub to_time_frame: Option<f64>,
    pub to_clip_id: Option<&'a str>,
    pub to_object_id: Option<&'a str>,
    /// constant, cycle, pingPong, continueSlope, cycleOffset
    pub extrapolation: Option<&'a str>,
    /// affine, limit, wave, noise, stepped
    pub kind: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for CurveEditFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("operation", &self.operation);
        out.optional("clipID", &self.clip_id);
        out.optional("ownerID", &self.owner_id);
        out.optional("curves", &self.curves);
        out.optional("keys", &self.keys);
        out.optional("fromFrame", &self.from_frame);
        out.optional("toFrame", &self.to_frame);
        out.optional("frame", &self.frame);
        out.optional("value", &self.value);
        out.optional("vector", &self.vector);
        out.optional("channel", &self.channel);
        out.optional("boneID", &self.bone_id);
        out.optional("elementID", &self.element_id);
        out.optional("key", &self.key);
        out.optional("interpolation", &self.interpolation);
        out.optional("ease", &self.ease);
        out.optional("direction", &self.direction);
        out.optional("frames", &self.frames);
        out.optional("toTimeFrame", &self.to_time_frame);
        out.optional("toClipID", &self.to_clip_id);
        out.optional("toObjectID", &self.to_object_id);
        out.optional("extrapolation", &self.extrapolation);
        out.optional("kind", &self.kind);
        out.optional("settings", &self.settings);
    }
}

/// What curve.edit returns.
#[derive(Clone, Debug)]
pub struct CurveEditResult {
    pub skipped: Vec<String>,
}

impl FromJson for CurveEditResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CurveEditResult {
            skipped: needed(json, "skipped")?,
        })
    }
}

/// The fields of marker.edit.
#[derive(Clone, Copy, Default)]
pub struct MarkerEditFields<'a> {
    /// add, update, remove
    pub operation: &'a str,
    pub marker_id: &'a str,
    pub clip_id: Option<&'a str>,
    pub name: Option<&'a str>,
    pub frame: Option<f64>,
    pub camera_id: Option<&'a str>,
    pub clear_camera: Option<bool>,
}

impl Fields for MarkerEditFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("operation", &self.operation);
        out.field("markerID", &self.marker_id);
        out.optional("clipID", &self.clip_id);
        out.optional("name", &self.name);
        out.optional("frame", &self.frame);
        out.optional("cameraID", &self.camera_id);
        out.optional("clearCamera", &self.clear_camera);
    }
}

/// The fields of clip.set.
#[derive(Clone, Copy, Default)]
pub struct ClipSetFields<'a> {
    pub clip_id: Option<&'a str>,
    pub name: Option<&'a str>,
    pub start_frame: Option<i64>,
    pub end_frame: Option<i64>,
}

impl Fields for ClipSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("clipID", &self.clip_id);
        out.optional("name", &self.name);
        out.optional("startFrame", &self.start_frame);
        out.optional("endFrame", &self.end_frame);
    }
}

/// What composite.get returns.
#[derive(Clone, Debug)]
pub struct CompositeGetResult {
    pub used_in_renders: bool,
    pub nodes: Vec<Json>,
    pub links: Vec<Json>,
    pub output_id: Option<String>,
    pub colors: String,
}

impl FromJson for CompositeGetResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CompositeGetResult {
            used_in_renders: needed(json, "usedInRenders")?,
            nodes: needed(json, "nodes")?,
            links: needed(json, "links")?,
            output_id: maybe(json, "outputID")?,
            colors: needed(json, "colors")?,
        })
    }
}

/// The fields of composite.look.
#[derive(Clone, Copy, Default)]
pub struct CompositeLookFields<'a> {
    pub look: &'a str,
    pub object_i_ds: Option<&'a [&'a str]>,
    pub distance: Option<f64>,
}

impl Fields for CompositeLookFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("look", &self.look);
        out.optional("objectIDs", &self.object_i_ds);
        out.optional("distance", &self.distance);
    }
}

/// The fields of composite.add.
#[derive(Clone, Copy, Default)]
pub struct CompositeAddFields<'a> {
    pub node_id: &'a str,
    pub operation: &'a str,
    pub name: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
    pub object_i_ds: Option<&'a [&'a str]>,
    pub material_i_ds: Option<&'a [&'a str]>,
    pub after_id: Option<&'a str>,
    pub from_id: Option<&'a str>,
    pub x: Option<f64>,
    pub y: Option<f64>,
}

impl Fields for CompositeAddFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("nodeID", &self.node_id);
        out.field("operation", &self.operation);
        out.optional("name", &self.name);
        out.optional("settings", &self.settings);
        out.optional("objectIDs", &self.object_i_ds);
        out.optional("materialIDs", &self.material_i_ds);
        out.optional("afterID", &self.after_id);
        out.optional("fromID", &self.from_id);
        out.optional("x", &self.x);
        out.optional("y", &self.y);
    }
}

/// What composite.add returns.
#[derive(Clone, Debug)]
pub struct CompositeAddResult {
    pub node_id: String,
}

impl FromJson for CompositeAddResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(CompositeAddResult {
            node_id: needed(json, "nodeID")?,
        })
    }
}

/// The fields of composite.set.
#[derive(Clone, Copy, Default)]
pub struct CompositeSetFields<'a> {
    pub node_id: &'a str,
    pub name: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
    pub object_i_ds: Option<&'a [&'a str]>,
    pub material_i_ds: Option<&'a [&'a str]>,
    pub x: Option<f64>,
    pub y: Option<f64>,
}

impl Fields for CompositeSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("nodeID", &self.node_id);
        out.optional("name", &self.name);
        out.optional("settings", &self.settings);
        out.optional("objectIDs", &self.object_i_ds);
        out.optional("materialIDs", &self.material_i_ds);
        out.optional("x", &self.x);
        out.optional("y", &self.y);
    }
}

/// The fields of composite.source.
#[derive(Clone, Copy, Default)]
pub struct CompositeSourceFields<'a> {
    pub node_id: &'a str,
    pub name: Option<&'a str>,
    pub scene_id: Option<&'a str>,
    pub view_layer_id: Option<&'a str>,
    pub camera_id: Option<&'a str>,
    pub image_id: Option<&'a str>,
}

impl Fields for CompositeSourceFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("nodeID", &self.node_id);
        out.optional("name", &self.name);
        out.optional("sceneID", &self.scene_id);
        out.optional("viewLayerID", &self.view_layer_id);
        out.optional("cameraID", &self.camera_id);
        out.optional("imageID", &self.image_id);
    }
}

/// The fields of composite.edit.
#[derive(Clone, Copy, Default)]
pub struct CompositeEditFields<'a> {
    pub operation: &'a str,
    pub node_id: Option<&'a str>,
    pub from_id: Option<&'a str>,
    pub input: Option<&'a str>,
    pub new_node_id: Option<&'a str>,
}

impl Fields for CompositeEditFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("operation", &self.operation);
        out.optional("nodeID", &self.node_id);
        out.optional("fromID", &self.from_id);
        out.optional("input", &self.input);
        out.optional("newNodeID", &self.new_node_id);
    }
}

/// The fields of materials.list.
#[derive(Clone, Copy, Default)]
pub struct MaterialsListFields {
    pub offset: Option<i64>,
    pub count: Option<i64>,
}

impl Fields for MaterialsListFields {
    fn write(&self, out: &mut Writer) {
        out.optional("offset", &self.offset);
        out.optional("count", &self.count);
    }
}

/// What materials.list returns.
#[derive(Clone, Debug)]
pub struct MaterialsListResult {
    pub total: i64,
    pub materials: Vec<Json>,
}

impl FromJson for MaterialsListResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MaterialsListResult {
            total: needed(json, "total")?,
            materials: needed(json, "materials")?,
        })
    }
}

/// The fields of images.list.
#[derive(Clone, Copy, Default)]
pub struct ImagesListFields {
    pub offset: Option<i64>,
    pub count: Option<i64>,
}

impl Fields for ImagesListFields {
    fn write(&self, out: &mut Writer) {
        out.optional("offset", &self.offset);
        out.optional("count", &self.count);
    }
}

/// What images.list returns.
#[derive(Clone, Debug)]
pub struct ImagesListResult {
    pub total: i64,
    pub images: Vec<Json>,
}

impl FromJson for ImagesListResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ImagesListResult {
            total: needed(json, "total")?,
            images: needed(json, "images")?,
        })
    }
}

/// The fields of material.slots.
#[derive(Clone, Copy, Default)]
pub struct MaterialSlotsFields<'a> {
    pub id: &'a str,
}

impl Fields for MaterialSlotsFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
    }
}

/// What material.slots returns.
#[derive(Clone, Debug)]
pub struct MaterialSlotsResult {
    pub slots: Vec<String>,
}

impl FromJson for MaterialSlotsResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MaterialSlotsResult {
            slots: needed(json, "slots")?,
        })
    }
}

/// The fields of material.add.
#[derive(Clone, Copy, Default)]
pub struct MaterialAddFields<'a> {
    pub material_id: &'a str,
    pub name: &'a str,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for MaterialAddFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("materialID", &self.material_id);
        out.field("name", &self.name);
        out.optional("settings", &self.settings);
    }
}

/// What material.add returns.
#[derive(Clone, Debug)]
pub struct MaterialAddResult {
    pub material_id: String,
    pub name: String,
}

impl FromJson for MaterialAddResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MaterialAddResult {
            material_id: needed(json, "materialID")?,
            name: needed(json, "name")?,
        })
    }
}

/// The fields of material.set.
#[derive(Clone, Copy, Default)]
pub struct MaterialSetFields<'a> {
    pub material_id: &'a str,
    pub name: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for MaterialSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("materialID", &self.material_id);
        out.optional("name", &self.name);
        out.optional("settings", &self.settings);
    }
}

/// The fields of material.copy.
#[derive(Clone, Copy, Default)]
pub struct MaterialCopyFields<'a> {
    pub material_id: &'a str,
    pub new_material_id: &'a str,
    pub name: Option<&'a str>,
}

impl Fields for MaterialCopyFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("materialID", &self.material_id);
        out.field("newMaterialID", &self.new_material_id);
        out.optional("name", &self.name);
    }
}

/// What material.copy returns.
#[derive(Clone, Debug)]
pub struct MaterialCopyResult {
    pub material_id: String,
    pub name: String,
}

impl FromJson for MaterialCopyResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MaterialCopyResult {
            material_id: needed(json, "materialID")?,
            name: needed(json, "name")?,
        })
    }
}

/// The fields of material.remove.
#[derive(Clone, Copy, Default)]
pub struct MaterialRemoveFields<'a> {
    pub material_id: &'a str,
}

impl Fields for MaterialRemoveFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("materialID", &self.material_id);
    }
}

/// What materials.removeUnused returns.
#[derive(Clone, Debug)]
pub struct MaterialsRemoveUnusedResult {
    pub material_i_ds: Vec<String>,
}

impl FromJson for MaterialsRemoveUnusedResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(MaterialsRemoveUnusedResult {
            material_i_ds: needed(json, "materialIDs")?,
        })
    }
}

/// The fields of material.assign.
#[derive(Clone, Copy, Default)]
pub struct MaterialAssignFields<'a> {
    pub id: &'a str,
    pub slot: Option<i64>,
    pub material_id: &'a str,
}

impl Fields for MaterialAssignFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("slot", &self.slot);
        out.field("materialID", &self.material_id);
    }
}

/// The fields of material.unassign.
#[derive(Clone, Copy, Default)]
pub struct MaterialUnassignFields<'a> {
    pub id: &'a str,
    pub slot: Option<i64>,
}

impl Fields for MaterialUnassignFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.optional("slot", &self.slot);
    }
}

/// The fields of material.texture.
#[derive(Clone, Copy, Default)]
pub struct MaterialTextureFields<'a> {
    pub material_id: &'a str,
    /// baseColor, normal, occlusion, metallicRoughness, emissive
    pub channel: &'a str,
    pub image_id: &'a str,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for MaterialTextureFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("materialID", &self.material_id);
        out.field("channel", &self.channel);
        out.field("imageID", &self.image_id);
        out.optional("settings", &self.settings);
    }
}

/// The fields of material.clearTexture.
#[derive(Clone, Copy, Default)]
pub struct MaterialClearTextureFields<'a> {
    pub material_id: &'a str,
    /// baseColor, normal, occlusion, metallicRoughness, emissive
    pub channel: &'a str,
}

impl Fields for MaterialClearTextureFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("materialID", &self.material_id);
        out.field("channel", &self.channel);
    }
}

/// What palette.get returns.
#[derive(Clone, Debug)]
pub struct PaletteGetResult {
    pub has_palette: bool,
    pub look: Option<String>,
    pub looks: Vec<String>,
    pub colors: Vec<Json>,
    pub painted_objects: Option<Vec<String>>,
}

impl FromJson for PaletteGetResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(PaletteGetResult {
            has_palette: needed(json, "hasPalette")?,
            look: maybe(json, "look")?,
            looks: needed(json, "looks")?,
            colors: needed(json, "colors")?,
            painted_objects: maybe(json, "paintedObjects")?,
        })
    }
}

/// The fields of palette.edit.
#[derive(Clone, Copy, Default)]
pub struct PaletteEditFields<'a> {
    pub collect: Option<bool>,
    pub swatches: Option<&'a [Json]>,
    pub looks: Option<&'a [Json]>,
    pub look: Option<&'a str>,
    pub links: Option<&'a [Json]>,
    pub fills: Option<&'a [Json]>,
    pub remove: Option<bool>,
}

impl Fields for PaletteEditFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("collect", &self.collect);
        out.optional("swatches", &self.swatches);
        out.optional("looks", &self.looks);
        out.optional("look", &self.look);
        out.optional("links", &self.links);
        out.optional("fills", &self.fills);
        out.optional("remove", &self.remove);
    }
}

/// What palette.edit returns.
#[derive(Clone, Debug)]
pub struct PaletteEditResult {
    pub notes: Vec<String>,
}

impl FromJson for PaletteEditResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(PaletteEditResult {
            notes: needed(json, "notes")?,
        })
    }
}

/// The fields of textures.combine.
#[derive(Clone, Copy, Default)]
pub struct TexturesCombineFields<'a> {
    pub ids: &'a [&'a str],
    pub name: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for TexturesCombineFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.optional("name", &self.name);
        out.optional("settings", &self.settings);
    }
}

/// What textures.combine returns.
#[derive(Clone, Debug)]
pub struct TexturesCombineResult {
    pub material_id: String,
    pub images: Json,
    pub notes: Vec<String>,
    pub sets: Vec<Json>,
}

impl FromJson for TexturesCombineResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(TexturesCombineResult {
            material_id: needed(json, "materialID")?,
            images: needed(json, "images")?,
            notes: needed(json, "notes")?,
            sets: needed(json, "sets")?,
        })
    }
}

/// The fields of textures.bake.
#[derive(Clone, Copy, Default)]
pub struct TexturesBakeFields<'a> {
    pub pairs: &'a [Json],
    pub maps: Option<&'a [&'a str]>,
    pub name: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for TexturesBakeFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("pairs", &self.pairs);
        out.optional("maps", &self.maps);
        out.optional("name", &self.name);
        out.optional("settings", &self.settings);
    }
}

/// What textures.bake returns.
#[derive(Clone, Debug)]
pub struct TexturesBakeResult {
    pub material_id: String,
    pub images: Json,
    pub notes: Vec<String>,
    pub sets: Vec<Json>,
}

impl FromJson for TexturesBakeResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(TexturesBakeResult {
            material_id: needed(json, "materialID")?,
            images: needed(json, "images")?,
            notes: needed(json, "notes")?,
            sets: needed(json, "sets")?,
        })
    }
}

/// The fields of textures.bakeLight.
#[derive(Clone, Copy, Default)]
pub struct TexturesBakeLightFields<'a> {
    pub ids: &'a [&'a str],
    pub name: Option<&'a str>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for TexturesBakeLightFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.optional("name", &self.name);
        out.optional("settings", &self.settings);
    }
}

/// What textures.bakeLight returns.
#[derive(Clone, Debug)]
pub struct TexturesBakeLightResult {
    pub image_id: String,
    pub material_i_ds: Vec<String>,
    pub width: i64,
    pub height: i64,
    pub notes: Vec<String>,
}

impl FromJson for TexturesBakeLightResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(TexturesBakeLightResult {
            image_id: needed(json, "imageID")?,
            material_i_ds: needed(json, "materialIDs")?,
            width: needed(json, "width")?,
            height: needed(json, "height")?,
            notes: needed(json, "notes")?,
        })
    }
}

/// The fields of textures.bakePointLight.
#[derive(Clone, Copy, Default)]
pub struct TexturesBakePointLightFields<'a> {
    pub ids: &'a [&'a str],
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for TexturesBakePointLightFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
        out.optional("settings", &self.settings);
    }
}

/// What textures.bakePointLight returns.
#[derive(Clone, Debug)]
pub struct TexturesBakePointLightResult {
    pub ids: Vec<String>,
    pub points: i64,
    pub notes: Vec<String>,
}

impl FromJson for TexturesBakePointLightResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(TexturesBakePointLightResult {
            ids: needed(json, "ids")?,
            points: needed(json, "points")?,
            notes: needed(json, "notes")?,
        })
    }
}

/// The fields of textures.removeLight.
#[derive(Clone, Copy, Default)]
pub struct TexturesRemoveLightFields<'a> {
    pub ids: &'a [&'a str],
}

impl Fields for TexturesRemoveLightFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("ids", &self.ids);
    }
}

/// The fields of modifiers.list.
#[derive(Clone, Copy, Default)]
pub struct ModifiersListFields<'a> {
    pub id: &'a str,
}

impl Fields for ModifiersListFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
    }
}

/// What modifiers.list returns.
#[derive(Clone, Debug)]
pub struct ModifiersListResult {
    pub modifiers: Vec<Json>,
}

impl FromJson for ModifiersListResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ModifiersListResult {
            modifiers: needed(json, "modifiers")?,
        })
    }
}

/// The fields of modifier.add.
#[derive(Clone, Copy, Default)]
pub struct ModifierAddFields<'a> {
    pub id: &'a str,
    pub modifier_id: &'a str,
    pub kind: &'a str,
    pub name: Option<&'a str>,
    pub enabled: Option<bool>,
    pub index: Option<i64>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for ModifierAddFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("modifierID", &self.modifier_id);
        out.field("kind", &self.kind);
        out.optional("name", &self.name);
        out.optional("enabled", &self.enabled);
        out.optional("index", &self.index);
        out.optional("settings", &self.settings);
    }
}

/// What modifier.add returns.
#[derive(Clone, Debug)]
pub struct ModifierAddResult {
    pub modifier_id: String,
}

impl FromJson for ModifierAddResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ModifierAddResult {
            modifier_id: needed(json, "modifierID")?,
        })
    }
}

/// The fields of modifier.set.
#[derive(Clone, Copy, Default)]
pub struct ModifierSetFields<'a> {
    pub id: &'a str,
    pub modifier_id: &'a str,
    pub name: Option<&'a str>,
    pub enabled: Option<bool>,
    pub settings: Option<&'a dyn Fields>,
}

impl Fields for ModifierSetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("modifierID", &self.modifier_id);
        out.optional("name", &self.name);
        out.optional("enabled", &self.enabled);
        out.optional("settings", &self.settings);
    }
}

/// The fields of modifier.move.
#[derive(Clone, Copy, Default)]
pub struct ModifierMoveFields<'a> {
    pub id: &'a str,
    pub modifier_id: &'a str,
    pub index: i64,
}

impl Fields for ModifierMoveFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("modifierID", &self.modifier_id);
        out.field("index", &self.index);
    }
}

/// The fields of modifier.remove.
#[derive(Clone, Copy, Default)]
pub struct ModifierRemoveFields<'a> {
    pub id: &'a str,
    pub modifier_id: &'a str,
}

impl Fields for ModifierRemoveFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("modifierID", &self.modifier_id);
    }
}

/// The fields of modifier.apply.
#[derive(Clone, Copy, Default)]
pub struct ModifierApplyFields<'a> {
    pub id: &'a str,
    pub modifier_id: &'a str,
}

impl Fields for ModifierApplyFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("modifierID", &self.modifier_id);
    }
}

/// What modifier.apply returns.
#[derive(Clone, Debug)]
pub struct ModifierApplyResult {
    pub vertex_count: i64,
    pub edge_count: i64,
    pub face_count: i64,
}

impl FromJson for ModifierApplyResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(ModifierApplyResult {
            vertex_count: needed(json, "vertexCount")?,
            edge_count: needed(json, "edgeCount")?,
            face_count: needed(json, "faceCount")?,
        })
    }
}

/// The fields of graph.get.
#[derive(Clone, Copy, Default)]
pub struct GraphGetFields<'a> {
    pub id: &'a str,
}

impl Fields for GraphGetFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
    }
}

/// What graph.get returns.
#[derive(Clone, Debug)]
pub struct GraphGetResult {
    pub nodes: Vec<Json>,
}

impl FromJson for GraphGetResult {
    fn from_json(json: &Json) -> Option<Self> {
        Some(GraphGetResult {
            nodes: needed(json, "nodes")?,
        })
    }
}

/// The fields of graph.mute.
#[derive(Clone, Copy, Default)]
pub struct GraphMuteFields<'a> {
    pub id: &'a str,
    pub node_id: &'a str,
    pub muted: bool,
}

impl Fields for GraphMuteFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
        out.field("nodeID", &self.node_id);
        out.field("muted", &self.muted);
    }
}

/// The fields of graph.clear.
#[derive(Clone, Copy, Default)]
pub struct GraphClearFields<'a> {
    pub id: &'a str,
}

impl Fields for GraphClearFields<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("id", &self.id);
    }
}

/// Every command by its own name.
impl Scene {
    /// Lists what this build of MacPoly supports.
    pub fn capabilities(&self) -> Result<CapabilitiesResult> {
        self.command("capabilities", &NoFields)
    }

    /// Lists the objects in the project, one page at a time.
    pub fn objects_list(&self, fields: ObjectsListFields) -> Result<ObjectsListResult> {
        self.command("objects.list", &fields)
    }

    /// Reads one object's name, position, rotation, scale and parent.
    pub fn object_get(&self, fields: ObjectGetFields) -> Result<ObjectGetResult> {
        self.command("object.get", &fields)
    }

    /// Adds a basic shape around its origin. size is its width, height and depth in meters, with the height 0 for a plane or circle. Without it each is 2 m wide, and a cube, sphere, cylinder or cone is 2 m high. A torus is 2.5 m wide and 0.5 m high.
    pub fn object_add(&self, fields: ObjectAddFields) -> Result<ObjectAddResult> {
        self.command("object.add", &fields)
    }

    /// Renames an object.
    pub fn object_rename(&self, fields: ObjectRenameFields) -> Result<()> {
        self.command("object.rename", &fields).map(|_: Json| ())
    }

    /// Moves, turns or scales an object. Values replace the current ones. degrees turn it around x, y and z, and rotation is a quaternion: give one of them.
    pub fn object_transform(&self, fields: ObjectTransformFields) -> Result<()> {
        self.command("object.transform", &fields).map(|_: Json| ())
    }

    /// Puts an object under a parent, or takes it out when there is no parent.
    pub fn object_parent(&self, fields: ObjectParentFields) -> Result<()> {
        self.command("object.parent", &fields).map(|_: Json| ())
    }

    /// Shows or hides objects in the view.
    pub fn object_visibility(&self, fields: ObjectVisibilityFields) -> Result<()> {
        self.command("object.visibility", &fields).map(|_: Json| ())
    }

    /// Locks objects so that they cannot be changed, or unlocks them.
    pub fn object_lock(&self, fields: ObjectLockFields) -> Result<()> {
        self.command("object.lock", &fields).map(|_: Json| ())
    }

    /// Moves objects into a collection.
    pub fn object_collection(&self, fields: ObjectCollectionFields) -> Result<()> {
        self.command("object.collection", &fields).map(|_: Json| ())
    }

    /// Sets the same values on many objects. Settings that are left out stay as they are on each. Objects without that part are named in skipped.
    pub fn objects_set(&self, fields: ObjectsSetFields) -> Result<ObjectsSetResult> {
        self.command("objects.set", &fields)
    }

    /// Puts a material on many objects, or changes the materials they have. A material changes on every object that uses it.
    pub fn objects_material(&self, fields: ObjectsMaterialFields) -> Result<ObjectsMaterialResult> {
        self.command("objects.material", &fields)
    }

    /// Changes one kind of modifier on many objects. Index counts from 0 among those of that kind.
    pub fn objects_modifier(&self, fields: ObjectsModifierFields) -> Result<ObjectsModifierResult> {
        self.command("objects.modifier", &fields)
    }

    /// Orders, groups and parents rows of the scene list: before or after another row, or inside a collection or object. Nothing moves in the scene.
    pub fn scene_arrange(&self, fields: SceneArrangeFields) -> Result<()> {
        self.command("scene.arrange", &fields).map(|_: Json| ())
    }

    /// Deletes objects and keeps their children.
    pub fn object_remove(&self, fields: ObjectRemoveFields) -> Result<()> {
        self.command("object.remove", &fields).map(|_: Json| ())
    }

    /// Lists the collections in the project, one page at a time.
    pub fn collections_list(&self, fields: CollectionsListFields) -> Result<CollectionsListResult> {
        self.command("collections.list", &fields)
    }

    /// Adds a collection, inside another one if you name it.
    pub fn collection_add(&self, fields: CollectionAddFields) -> Result<CollectionAddResult> {
        self.command("collection.add", &fields)
    }

    /// Renames, moves, shows, hides or locks a collection.
    pub fn collection_set(&self, fields: CollectionSetFields) -> Result<()> {
        self.command("collection.set", &fields).map(|_: Json| ())
    }

    /// Lists the selected objects. The last one is active.
    pub fn selection_get(&self) -> Result<SelectionGetResult> {
        self.command("selection.get", &NoFields)
    }

    /// Selects objects. The last one becomes active.
    pub fn selection_set(&self, fields: SelectionSetFields) -> Result<SelectionSetResult> {
        self.command("selection.set", &fields)
    }

    /// Reads one number, such as translation.x.
    pub fn property_get(&self, fields: PropertyGetFields) -> Result<PropertyGetResult> {
        self.command("property.get", &fields)
    }

    /// Sets one number, such as translation.x.
    pub fn property_set(&self, fields: PropertySetFields) -> Result<PropertySetResult> {
        self.command("property.set", &fields)
    }

    /// Reads the geometry of an object.
    pub fn mesh_read(&self, fields: MeshReadFields) -> Result<MeshReadResult> {
        self.command("mesh.read", &fields)
    }

    /// Adds an object with its own geometry.
    pub fn mesh_add(&self, fields: MeshAddFields) -> Result<MeshAddResult> {
        self.command("mesh.add", &fields)
    }

    /// Replaces the geometry of an object.
    pub fn mesh_replace(&self, fields: MeshReplaceFields) -> Result<MeshReplaceResult> {
        self.command("mesh.replace", &fields)
    }

    /// Moves the points of a mesh without changing its faces.
    pub fn mesh_positions(&self, fields: MeshPositionsFields) -> Result<()> {
        self.command("mesh.positions", &fields).map(|_: Json| ())
    }

    /// Runs one mesh operation, such as extrude or bevel, on part of a mesh. Pick the part in words with part. Which part, in words: top, bottom, left, right, front, back or sides, also with rim, as in "top rim". "vertical edges", "sharp edges", "open edges", "edges between top and sides", "faces facing up", "upper half", "above 80%", "material Oak", "group Lip", "bone Head", "near Handle within 0.02". Join with and, narrow with on, leave out with except. Front is +Z in the object's own axes.
    pub fn mesh_edit(&self, fields: MeshEditFields) -> Result<MeshEditResult> {
        self.command("mesh.edit", &fields)
    }

    /// Brings a mesh down to a number of triangles and keeps its outline, maps, materials and bone weights.
    pub fn mesh_reduce(&self, fields: MeshReduceFields) -> Result<MeshReduceResult> {
        self.command("mesh.reduce", &fields)
    }

    /// Lists the UV maps and color layers of a mesh.
    pub fn mesh_layers(&self, fields: MeshLayersFields) -> Result<MeshLayersResult> {
        self.command("mesh.layers", &fields)
    }

    /// Adds a UV map or color layer and makes it the one to edit. A UV map starts as a copy of the present one.
    pub fn mesh_add_layer(&self, fields: MeshAddLayerFields) -> Result<MeshAddLayerResult> {
        self.command("mesh.addLayer", &fields)
    }

    /// Renames or moves a UV map or color layer, or makes it the one to edit or to render.
    pub fn mesh_set_layer(&self, fields: MeshSetLayerFields) -> Result<()> {
        self.command("mesh.setLayer", &fields).map(|_: Json| ())
    }

    /// Removes a UV map or color layer.
    pub fn mesh_remove_layer(&self, fields: MeshRemoveLayerFields) -> Result<()> {
        self.command("mesh.removeLayer", &fields).map(|_: Json| ())
    }

    /// Paints the colors that a mesh carries itself, along a line of places on its surface in world meters. No image or UV map is needed. Colors are linear. paletteColor names a color of the palette instead. wholeFaces gives each face one flat color.
    pub fn mesh_paint_colors(&self, fields: MeshPaintColorsFields) -> Result<MeshPaintColorsResult> {
        self.command("mesh.paintColors", &fields)
    }

    /// Fills a mesh, or some of its faces, with one linear color.
    pub fn mesh_fill_colors(&self, fields: MeshFillColorsFields) -> Result<()> {
        self.command("mesh.fillColors", &fields).map(|_: Json| ())
    }

    /// Splits the faces of cloth or a soft body that has too few to bend.
    pub fn physics_refine(&self, fields: PhysicsRefineFields) -> Result<PhysicsRefineResult> {
        self.command("physics.refine", &fields)
    }

    /// Adds a light. The strength of a directional light is in lux and starts at 5. A point light starts at 50 and a spot at 80, in candela. An area light starts at 18, and is 2 m by 1.5 m.
    pub fn light_add(&self, fields: LightAddFields) -> Result<LightAddResult> {
        self.command("light.add", &fields)
    }

    /// Changes a light. Settings that are left out stay as they are.
    pub fn light_set(&self, fields: LightSetFields) -> Result<()> {
        self.command("light.set", &fields).map(|_: Json| ())
    }

    /// Adds a camera. Pictures use it from then on, unless active is false.
    pub fn camera_add(&self, fields: CameraAddFields) -> Result<CameraAddResult> {
        self.command("camera.add", &fields)
    }

    /// Changes a camera, or makes it the one that pictures use. Settings that are left out stay as they are.
    pub fn camera_set(&self, fields: CameraSetFields) -> Result<()> {
        self.command("camera.set", &fields).map(|_: Json| ())
    }

    /// Points a light or a camera at a place. Other objects turn the side to it that faces away from you in the front view.
    pub fn object_look_at(&self, fields: ObjectLookAtFields) -> Result<()> {
        self.command("object.lookAt", &fields).map(|_: Json| ())
    }

    /// Adds a box of smoke, fire or fog, on the ground unless you place it. Fog shows at once. Smoke and fire need an emitter and the tool volume_bake.
    pub fn volume_add(&self, fields: VolumeAddFields) -> Result<VolumeAddResult> {
        self.command("volume.add", &fields)
    }

    /// Changes smoke, fire or fog. Settings that are left out stay as they are. With a new size, keep names sides of the box that stay in place.
    pub fn volume_set(&self, fields: VolumeSetFields) -> Result<()> {
        self.command("volume.set", &fields).map(|_: Json| ())
    }

    /// Lets a mesh give off smoke or fire, or changes how it does.
    pub fn volume_emitter(&self, fields: VolumeEmitterFields) -> Result<()> {
        self.command("volume.emitter", &fields).map(|_: Json| ())
    }

    /// Lets smoke or fire flow around a mesh.
    pub fn volume_obstacle(&self, fields: VolumeObstacleFields) -> Result<()> {
        self.command("volume.obstacle", &fields).map(|_: Json| ())
    }

    /// Takes a mesh out of the emitters and obstacles of smoke or fire.
    pub fn volume_remove_source(&self, fields: VolumeRemoveSourceFields) -> Result<()> {
        self.command("volume.removeSource", &fields).map(|_: Json| ())
    }

    /// Lets a mesh give off particles, or changes them. A starter sets everything at once, and settings change it further.
    pub fn particles_set(&self, fields: ParticlesSetFields) -> Result<()> {
        self.command("particles.set", &fields).map(|_: Json| ())
    }

    /// Stops a mesh from giving off particles.
    pub fn particles_remove(&self, fields: ParticlesRemoveFields) -> Result<()> {
        self.command("particles.remove", &fields).map(|_: Json| ())
    }

    /// Adds wind, a vortex, an attraction or turbulence. With nearID it stands beside that object, and wind blows toward it.
    pub fn force_add(&self, fields: ForceAddFields) -> Result<ForceAddResult> {
        self.command("force.add", &fields)
    }

    /// Changes a force, or turns an empty object into one.
    pub fn force_set(&self, fields: ForceSetFields) -> Result<()> {
        self.command("force.set", &fields).map(|_: Json| ())
    }

    /// Makes a force a plain empty object again.
    pub fn force_remove(&self, fields: ForceRemoveFields) -> Result<()> {
        self.command("force.remove", &fields).map(|_: Json| ())
    }

    /// Breaks a closed mesh into solid pieces that are ready for physics, and hides the original.
    pub fn shatter_break_(&self, fields: ShatterBreakFields) -> Result<ShatterBreakResult> {
        self.command("shatter.break", &fields)
    }

    /// Changes the strength or the mass of shattered pieces that hold together. Name a piece or the original.
    pub fn shatter_set(&self, fields: ShatterSetFields) -> Result<()> {
        self.command("shatter.set", &fields).map(|_: Json| ())
    }

    /// Deletes the pieces and brings the original back as it was.
    pub fn shatter_restore(&self, fields: ShatterRestoreFields) -> Result<ShatterRestoreResult> {
        self.command("shatter.restore", &fields)
    }

    /// Lists the armatures in the project.
    pub fn rigs_list(&self) -> Result<RigsListResult> {
        self.command("rigs.list", &NoFields)
    }

    /// Puts objects on a bone, such as a sword in a hand. They stay where they are, move onto the bone when place is bone, or go into the closed hand when place is hand.
    pub fn object_attach_to_bone(&self, fields: ObjectAttachToBoneFields) -> Result<ObjectAttachToBoneResult> {
        self.command("object.attachToBone", &fields)
    }

    /// Lets a bone take objects from a frame on.
    pub fn object_pick_up(&self, fields: ObjectPickUpFields) -> Result<ObjectPickUpResult> {
        self.command("object.pickUp", &fields)
    }

    /// Lets go of objects from a frame on. They stay where they are at that frame.
    pub fn object_let_go(&self, fields: ObjectLetGoFields) -> Result<ObjectLetGoResult> {
        self.command("object.letGo", &fields)
    }

    /// Takes objects off their bone for the whole animation, and leaves them where they are at the frame.
    pub fn object_detach_from_bone(&self, fields: ObjectDetachFromBoneFields) -> Result<ObjectDetachFromBoneResult> {
        self.command("object.detachFromBone", &fields)
    }

    /// Lists the bones, bone groups, saved poses, IK chains and driven shapes of an armature.
    pub fn rig_get(&self, fields: RigGetFields) -> Result<RigGetResult> {
        self.command("rig.get", &fields)
    }

    /// Deletes an armature. Meshes bound to it keep their shape.
    pub fn rig_remove(&self, fields: RigRemoveFields) -> Result<()> {
        self.command("rig.remove", &fields).map(|_: Json| ())
    }

    /// Protects the weights of a bone from changes, or frees them.
    pub fn rig_lock_bone(&self, fields: RigLockBoneFields) -> Result<()> {
        self.command("rig.lockBone", &fields).map(|_: Json| ())
    }

    /// Reads which bones move each point of a mesh. joints and weights hold four numbers for each point, in the order of mesh.read, and joints counts the bones from 0. When points follow more than four bones, moreJoints and moreWeights hold four more numbers for each point.
    pub fn rig_get_weights(&self, fields: RigGetWeightsFields) -> Result<RigGetWeightsResult> {
        self.command("rig.getWeights", &fields)
    }

    /// Sets exact weights in the form that rig.getWeights gives. indices names some points, counted from 0, and the others keep theirs. Without it there are weights for every point. moreJoints and moreWeights are for points with five to eight bones, and leaving them out gives each point up to four.
    pub fn rig_set_weights(&self, fields: RigSetWeightsFields) -> Result<RigSetWeightsResult> {
        self.command("rig.setWeights", &fields)
    }

    /// Takes bones away for a game, in one undo step. What they pulled on goes to the bones around them that move most alike, and every clip keeps its look. Without count, all the bones that are named go. With count, at most that many of them stay, and MacPoly removes the ones that show the least. shift says how far the surface moves at most, in meters, and is missing when no clip moves the armature. Bones that a goal, a grip or an attached object needs are refused.
    pub fn rig_reduce_bones(&self, fields: RigReduceBonesFields) -> Result<RigReduceBonesResult> {
        self.command("rig.reduceBones", &fields)
    }

    /// Puts a bone under another bone without moving it. Leave parentBoneID out for a root bone.
    pub fn rig_parent_bone(&self, fields: RigParentBoneFields) -> Result<()> {
        self.command("rig.parentBone", &fields).map(|_: Json| ())
    }

    /// Copies a bone and those below it to the other side.
    pub fn rig_mirror_bone(&self, fields: RigMirrorBoneFields) -> Result<RigMirrorBoneResult> {
        self.command("rig.mirrorBone", &fields)
    }

    /// Changes the groups that color and hide bones for the person who poses. ready adds groups for body, arms, legs and more next to the ones that are there, colors gives groups their colors while none has one, showAll shows every bone, and add, update and remove work on one group. bones replaces what is in the group. Hidden bones keep working.
    pub fn rig_group(&self, fields: RigGroupFields) -> Result<RigGroupResult> {
        self.command("rig.group", &fields)
    }

    /// Deletes a saved pose.
    pub fn rig_remove_pose(&self, fields: RigRemovePoseFields) -> Result<()> {
        self.command("rig.removePose", &fields).map(|_: Json| ())
    }

    /// Hands bones over to IK (value 1) or back to their own turns (value 0) without a jump.
    pub fn rig_match_ik(&self, fields: RigMatchIkFields) -> Result<()> {
        self.command("rig.matchIK", &fields).map(|_: Json| ())
    }

    /// Removes an IK chain.
    pub fn rig_remove_ik(&self, fields: RigRemoveIkFields) -> Result<()> {
        self.command("rig.removeIK", &fields).map(|_: Json| ())
    }

    /// Lets the turn of a bone bring in a shape. Without a rotation, the bone's present pose brings it in fully. Set enabled to false to stop.
    pub fn rig_drive_shape(&self, fields: RigDriveShapeFields) -> Result<()> {
        self.command("rig.driveShape", &fields).map(|_: Json| ())
    }

    /// Adds a character with bones, weights, colors and ready moves. Its feet stay flat and do not slide. The detail goes from lowPoly, about 820 triangles, to highest, with separate fingers and about 250,000. The face gets shape keys with the names of ARKit, such as eyeBlinkLeft and jawOpen, unless expressions is false, and blinks by itself unless blinks is false. The faceStyle anime gives a drawn face on a grown-up body, which character.face can shape. From medium detail on, hands is full, with a bone for every finger joint, unless you choose simple. Colors are linear.
    pub fn character_add(&self, fields: CharacterAddFields) -> Result<CharacterAddResult> {
        self.command("character.add", &fields)
    }

    /// Gives a character hair that follows its head and goes out to games with it, or changes hair that this command made. Use the ID of that hair to change it. Leave out what should stay. Locks are solid and suit low-poly characters, cards are strips with a picture of strands, and strands are fine hairs for pictures, which games do not get. Color is linear. twin_braids, flowing, layered, high_ponytail, ribbon_braids are drawn in layers of pointed locks and braids. The reply lists their layers, and layers changes them: {name, rename, like, remove, kind: locks, braid or bow, guides, traced, mirrored, ribbon, seed, locks, length, width, thickness, taper, fold, smoothing, bend, twist, curl, split, strays, spread, bunch, mess, depth, gaps, shine, plaits, lines, roundness, tuft}. A new name makes a layer from guides, or from the layer named in like. Braids and long locks get bones of their own. swing goes from 0, fixed to the head, to 1, and stiffness from 0, loose, to 1, springy. overEyes is how much of the eyes the hair may cover: at 0 every lock ends above them or bends around them, also on a head with other eyes, and 1 lets it fall as drawn. A new drawn style has 0.3. shineHeight is how high the band of light runs, from 0 over the fringe to 1 near the top, shineStrength how bright it is, from 0 like the hair to 1 white, and darkness how dark gaps, roots and undersides are, from 0 like the hair to 1 black. The band is as wide as shine says in each layer, and gaps opens dark gaps between its locks. ribbonColor colors the ribbons. Drawn hair starts with clean tones and ink lines, which material settings can change. A guide is a list of points [x, y, z] from root to tip. 1 is the height of the head, 0 its middle, x goes to its left, y up and z to the face. To draw hair after a picture, say in picture where its head stands: {center: [x, y] in pixels from the upper left corner, size: pixels from chin to crown, turn, nod, lean in degrees}. Then traced takes lines over the picture instead of guides, with points [x, y], [x, y, lift] or [x, y, lift, depth]. They lie lift over the skin, 0.1 unless given, or at a depth toward whoever looks, counted from the middle of the head, for hair that hangs free. locks: How many locks follow each guide. length: How long the hair is, as a share of its guides. 1 ends where they end. On a bow, sets the length of the tails. width: Half the width of a lock or braid, or the size of a bow. 1 is the height of the head. thickness: How thick a lock, braid or bow loop is. 1 is the height of the head. taper: 0 stays wide and closes in a short point, 1 narrows all the way. fold: Soften the bow loops, deepen the pleats and let one tail fall farther. smoothing: Round the turns of a lock and add detail along its curve. 0 follows the original guide. The root and tip stay in place. bend: How far a lock swings to one side and back on its way. twist: How often a lock turns around itself. A braid turns its front to one side instead: 0.25 is a quarter turn. curl: 0 is straight, 1 winds in ringlets. split: Into how many points the tip of a lock divides. strays: Fine strands that leave each guide and go their own way. spread: How far the locks of a guide lie apart at the root. bunch: How far the locks of a guide come together at the tip. mess: How far the locks differ in length and place. depth: How much of the hair takes the darker tone: roots, undersides and locks below others. gaps: How wide the dark gaps between locks are. They begin wide at the root and run out toward the tip. shine: How tall the band of light across the locks is. 0 leaves it out. plaits: How often the strands of a braid cross. lines: How densely fine drawn lines run along each strand of a braid. They add no triangles. roundness: How round the links of a braid are. 0 takes the fewest triangles, for games, and 1 is for pictures from close by. tuft: How long the loose end of a braid is. 1 is the height of the head.
    pub fn character_hair(&self, fields: CharacterHairFields) -> Result<CharacterHairResult> {
        self.command("character.hair", &fields)
    }

    /// Shapes the face of a character that was added with faceStyle anime, or gives it a look. Changes made by hand stay. Each setting goes from -1 to 1, and 0 is the plain style. The settings are faceLength, faceWidth, jaw, chin, cheeks, definition, eyeWidth, eyeHeight, eyeTilt, eyeSpacing, eyeLevel, upperLid, lashes, lashTips, lowerLashes, iris, highlight, browHeight, browTilt, browArch, browThickness, noseSize, noseLevel, noseShade, mouthWidth, mouthLevel, lips, lipColor, blush. A preset is a face to start from, and the settings change it further. What is not named stays, unless reset or a preset is given. The amount of a look goes from 0 to 1.
    pub fn character_face(&self, fields: CharacterFaceFields) -> Result<CharacterFaceResult> {
        self.command("character.face", &fields)
    }

    /// Lets a face blink by itself about every four seconds, or stops it with enabled set to false. The mesh needs a shape that closes the eyes, with blink in its name. New characters blink already.
    pub fn character_blink(&self, fields: CharacterBlinkFields) -> Result<CharacterBlinkResult> {
        self.command("character.blink", &fields)
    }

    /// Gathers cloth into folds around a character: a layered skirt at the waist, a frilled collar at the neck, puffed sleeves, or cuffs at the wrists. It fits every body and its clothes, and moves with the bones. Put clothes on first. Use the ID of a ruffle to change it, and leave out what should stay. Settings: style (layeredSkirt, cardSkirt, overskirt, heavyCloth, coatTails, collar, sleeves, cuffs, a finished look to begin with), layers (1 to 8), length (0.3 to 2), fullness (1.1 to 4), depth (0 to 1), evenness (0 to 1), flare (0 to 1), rise (0 to 0.8), opening (0 to 0.92), points (0 to 1), facing (-180 to 180), slit (0 to 0.9), spread (0.15 to 1), top (0.15 to 0.8), start (-0.5 to 3), lift (0 to 1), swirl (-1 to 1), gathers (0 to 1), creases (0 to 1), waves (0 to 1), laceDepth (0.2 to 1.5), bloomersLength (0.8 to 1.9), tails (0 to 0.9), border (0 to 1), over (0 to 9), swing (0 to 1), stiffness (0 to 1), symbolSize (0.5 to 1.4), symbolRows (0 to 1), edge (plain, folded, lace), print (none, cardSuits, trim, dots, stripes, checks), symbols (texts such as heart 1 -20 0.5 0.8 for the symbol, its tier, angle, height and size), stitches (true or false), bloomers (true or false, short ones under a skirt that keep hips and upper thighs covered), color and trim (linear red, green, blue), seed, and triangles as a limit, where 0 takes it away.
    pub fn character_ruffle(&self, fields: CharacterRuffleFields) -> Result<CharacterRuffleResult> {
        self.command("character.ruffle", &fields)
    }

    /// Poses the fingers of a character with full hands, or closes them around the object gripID until each finger touches it. pose is blended with toward by amount, from 0 to 1. curl, spread and thumb go on top, from -1 to 1. Without a clip the pose holds in the still pose and in every clip that moves these fingers. With a clip and a frame it sets one key. With gripID the palm goes to the object first: what a hand carries settles into it and keeps its direction, and to anything else the hand moves with its arm. The pose hip lays the palm on the side of the waist, in the clip, or in the still pose without one. wrist false moves only the fingers. grasp says how to hold gripID: pinch between the tips of thumb and index finger, between with index and middle finger, around with the whole hand, or auto, which pinches what is thinner than about a centimeter. With a pinch, curl and spread move only the free fingers.
    pub fn character_hands(&self, fields: CharacterHandsFields) -> Result<CharacterHandsResult> {
        self.command("character.hands", &fields)
    }

    /// Dresses a character in clothes that fit its body, bend with it and go out to games with it. Name an outfit, or pieces: trousers, shirt, boots, jacket, hat, gloves. What it wears already stays on, unless replace is true. The settings change the pieces that are named, or all it wears. bootShape heeled gives boots a block heel, a slim ankle and a worn toe. shirtShape blouse gives a shirt a tucked hem and gathered button front. Colors are linear.
    pub fn character_dress(&self, fields: CharacterDressFields) -> Result<CharacterDressResult> {
        self.command("character.dress", &fields)
    }

    /// Puts belts, straps, cuffs and boot lacing on a character, over its clothes. They bend with it and go out to games with it. Dress it first. strapSet adds a ready set. strap adds one strap, or changes the one that id names; an unused id becomes the new strap's. What is left out stays. remove takes off that strap, or all. strap is {name, form, part, height, span, sweep, tilt, lean, turn, points, closed, width, thickness, edge, overlap, holes, stitched, eyelets, bow, panels, dip, fittings, leather, metal, thread, detail}. form is strap or lacing or corset or sole. part is neck, chest, waist, hips, corset, left_upper_arm, right_upper_arm, left_forearm, right_forearm, left_shoulder, right_shoulder, left_foot, right_foot, left_thigh, right_thigh, left_shin, right_shin. height goes from 0 to 1 up the part. span 0 goes around the part, and more goes up along it, which a lacing needs. Over a shoulder, span is how far down both ends reach. sweep 360 closes, and fewer degrees leave a strap open around turn. A corset has panels, and dip is how far its lower edge comes to a point in front. The width of a corset or a sole is its height. turn is where it closes, in degrees from the front toward the left. Sizes are in meters. fittings are {kind, place, size, count, spacing}, with place from 0 to 1 along the strap and kind buckle, loop, rivet, ring, pouch, vial, key, watch, tail. Colors look like #6b4a2f. Each hanging piece turns on a bone of its own, named under hooks.
    pub fn character_strap(&self, fields: CharacterStrapFields) -> Result<CharacterStrapResult> {
        self.command("character.strap", &fields)
    }

    /// Gives an armature of a person ready moves, worked out for its own legs: idle, walk, run, jump, attack, frontFlip, backFlip, sideFlip, wave, nod, shakeHead, point, cheer, sitDown, talk, dance, swordReady, swordSlash, twoHandReady, twoHandChop, bowReady, bowShot, staffReady, staffStrike, shoulderCarry, carryWalk, rifleReady, rifleAim, rifleFire, rifleReload, rifleRun, pistolReady, pistolAim, pistolFire, pistolReload, pistolRun. Leave moves out for the first five. The clip of sitDown stays seated, and its seat is how high a chair has to be and how far behind, in meters. Weapon moves also return the grip: where a handle goes in the right hand. Gun moves return gunGrip: how the gun lies in the hand and where its parts are, in meters.
    pub fn character_moves(&self, fields: CharacterMovesFields) -> Result<CharacterMovesResult> {
        self.command("character.moves", &fields)
    }

    /// Makes a rifle or a pistol that fits a character, puts it in its right hand and writes its moves: ready, aim, fire, reload and run. The bolt or slide and the magazine move in the clips. Give three new IDs: for the gun, its bolt or slide, and its magazine. A gun of this kind in the hand is used again, and a gun of the other kind is hidden.
    pub fn character_gun(&self, fields: CharacterGunFields) -> Result<CharacterGunResult> {
        self.command("character.gun", &fields)
    }

    /// Adds a four-legged animal with bones, weights, colors and moves. The dog, the horse and the deer are one body with other numbers, so set some to get another animal. Lengths are shares of the shoulder height, and angles are in degrees. Colors are linear.
    pub fn animal_add(&self, fields: AnimalAddFields) -> Result<AnimalAddResult> {
        self.command("animal.add", &fields)
    }

    /// Changes the shape, size or colors of an animal from animal.add. What you leave out stays. Naming an animal starts from its usual numbers. The place, the bones, the materials and the clips stay, and its moves are made again for the new legs.
    pub fn animal_shape(&self, fields: AnimalShapeFields) -> Result<AnimalShapeResult> {
        self.command("animal.shape", &fields)
    }

    /// Gives an animal from animal.add its moves, worked out for its own legs: idle, walk, trot, run, turnLeft, turnRight. Leave moves out for all of them.
    pub fn animal_moves(&self, fields: AnimalMovesFields) -> Result<AnimalMovesResult> {
        self.command("animal.moves", &fields)
    }

    /// Tells how fast a game has to move the character in each clip, and finds sliding feet, loops that jump, flights that fall too fast or too slowly, and gaps at joints.
    pub fn motion_check(&self, fields: MotionCheckFields) -> Result<MotionCheckResult> {
        self.command("motion.check", &fields)
    }

    /// Brings a clip of one armature to another with other proportions, bone names or rest pose. Planted feet stay planted. Bones are matched on their own. Correct them with bones and sourceBones, one for one.
    pub fn motion_transfer(&self, fields: MotionTransferFields) -> Result<MotionTransferResult> {
        self.command("motion.transfer", &fields)
    }

    /// Moves keys in time by frames, and in value by an amount. Rotation counts in degrees. Choose keys by owner, curve, ID or frames, or leave all of these out for the whole clip.
    pub fn key_move(&self, fields: KeyMoveFields) -> Result<()> {
        self.command("key.move", &fields).map(|_: Json| ())
    }

    /// Stretches the time between keys about a frame that stays in place. A factor of 2 is half the speed.
    pub fn key_scale(&self, fields: KeyScaleFields) -> Result<()> {
        self.command("key.scale", &fields).map(|_: Json| ())
    }

    /// Turns the curve handle on one side of one key. The slope is units a second, and the weight is the share of the segment it spans.
    pub fn key_handle(&self, fields: KeyHandleFields) -> Result<()> {
        self.command("key.handle", &fields).map(|_: Json| ())
    }

    /// Deletes keys. Choose them by owner, curve, ID or frames.
    pub fn key_remove(&self, fields: KeyRemoveFields) -> Result<()> {
        self.command("key.remove", &fields).map(|_: Json| ())
    }

    /// Sets, copies, cuts or duplicates keys, eases them, or changes what a curve does between and outside its keys. insert puts a key at frame on one curve, or on a channel of its owner: position, rotation, scale or a single value such as lightIntensity.
    pub fn curve_edit(&self, fields: CurveEditFields) -> Result<CurveEditResult> {
        self.command("curve.edit", &fields)
    }

    /// Adds, changes or removes a timeline marker. From a marker with a camera on, the shot uses that camera.
    pub fn marker_edit(&self, fields: MarkerEditFields) -> Result<()> {
        self.command("marker.edit", &fields).map(|_: Json| ())
    }

    /// Renames a clip or changes its first and last frame. A loop key right after the end moves along.
    pub fn clip_set(&self, fields: ClipSetFields) -> Result<()> {
        self.command("clip.set", &fields).map(|_: Json| ())
    }

    /// Lists the steps that finish renders: color, glow, masks and blending. Each node comes with its settings and place.
    pub fn composite_get(&self) -> Result<CompositeGetResult> {
        self.command("composite.get", &NoFields)
    }

    /// Replaces the compositing with a ready look and uses it in renders, unless that was switched off. Object in Color keeps the color of the given objects. Looks with distance start that many meters from the camera, or 5.
    pub fn composite_look(&self, fields: CompositeLookFields) -> Result<()> {
        self.command("composite.look", &fields).map(|_: Json| ())
    }

    /// Adds a step where it has an effect right away: after one node, or before the finished picture. With fromID only that node is connected to it. compositeOperations lists the operations and their settings.
    pub fn composite_add(&self, fields: CompositeAddFields) -> Result<CompositeAddResult> {
        self.command("composite.add", &fields)
    }

    /// Changes a step. Settings that are left out stay as they are. objectIDs and materialIDs choose what a mask covers.
    pub fn composite_set(&self, fields: CompositeSetFields) -> Result<()> {
        self.command("composite.set", &fields).map(|_: Json| ())
    }

    /// Chooses what a source or mask reads: an image of the project, or a render by another camera, scene or view layer. Without any, the shot.
    pub fn composite_source(&self, fields: CompositeSourceFields) -> Result<()> {
        self.command("composite.source", &fields).map(|_: Json| ())
    }

    /// Connects, copies, mutes or removes steps, chooses the finished picture, or decides whether renders use the compositing. colorsLikeScene gives the picture the exposure and tone mapping of the scene, colorsAsInFile leaves the colors of images as they are. connect goes from fromID to nodeID, and disconnect without input frees every input.
    pub fn composite_edit(&self, fields: CompositeEditFields) -> Result<()> {
        self.command("composite.edit", &fields).map(|_: Json| ())
    }

    /// Lists the materials in the project, one page at a time.
    pub fn materials_list(&self, fields: MaterialsListFields) -> Result<MaterialsListResult> {
        self.command("materials.list", &fields)
    }

    /// Lists the images in the project, one page at a time.
    pub fn images_list(&self, fields: ImagesListFields) -> Result<ImagesListResult> {
        self.command("images.list", &fields)
    }

    /// Lists the material in each slot of an object. An empty slot is null.
    pub fn material_slots(&self, fields: MaterialSlotsFields) -> Result<MaterialSlotsResult> {
        self.command("material.slots", &fields)
    }

    /// Adds a material.
    pub fn material_add(&self, fields: MaterialAddFields) -> Result<MaterialAddResult> {
        self.command("material.add", &fields)
    }

    /// Renames a material or changes its settings. materials.list shows the IDs.
    pub fn material_set(&self, fields: MaterialSetFields) -> Result<()> {
        self.command("material.set", &fields).map(|_: Json| ())
    }

    /// Makes a copy of a material.
    pub fn material_copy(&self, fields: MaterialCopyFields) -> Result<MaterialCopyResult> {
        self.command("material.copy", &fields)
    }

    /// Deletes a material that no object uses.
    pub fn material_remove(&self, fields: MaterialRemoveFields) -> Result<()> {
        self.command("material.remove", &fields).map(|_: Json| ())
    }

    /// Deletes every material that no object uses.
    pub fn materials_remove_unused(&self) -> Result<MaterialsRemoveUnusedResult> {
        self.command("materials.removeUnused", &NoFields)
    }

    /// Puts a material on an object.
    pub fn material_assign(&self, fields: MaterialAssignFields) -> Result<()> {
        self.command("material.assign", &fields).map(|_: Json| ())
    }

    /// Empties a material slot of an object.
    pub fn material_unassign(&self, fields: MaterialUnassignFields) -> Result<()> {
        self.command("material.unassign", &fields).map(|_: Json| ())
    }

    /// Uses an image that is already in the project as a texture.
    pub fn material_texture(&self, fields: MaterialTextureFields) -> Result<()> {
        self.command("material.texture", &fields).map(|_: Json| ())
    }

    /// Removes a texture from a material.
    pub fn material_clear_texture(&self, fields: MaterialClearTextureFields) -> Result<()> {
        self.command("material.clearTexture", &fields).map(|_: Json| ())
    }

    /// Reads the palette of the project: its colors, its looks and what follows them.
    pub fn palette_get(&self) -> Result<PaletteGetResult> {
        self.command("palette.get", &NoFields)
    }

    /// Changes the palette of the project, and everything that follows it, in one step. look chooses the look that shows. swatches are {name, color, roughness, metallic, looks: [{look, color}], rename, remove}, with colors such as #6b4a2f. looks are {name, like, rename, remove}. links are {material, color}, by name. fills are {object, color, faces}. collect gathers the colors that the project has. remove takes the palette away.
    pub fn palette_edit(&self, fields: PaletteEditFields) -> Result<PaletteEditResult> {
        self.command("palette.edit", &fields)
    }

    /// Gives several textured objects one material with one shared set of images and a new UV map, looking the same as before. Materials that cannot be one, such as with another clear coat, get a set of their own, also when they are on one object.
    pub fn textures_combine(&self, fields: TexturesCombineFields) -> Result<TexturesCombineResult> {
        self.command("textures.combine", &fields)
    }

    /// Draws what detailed objects show into one set of images for their low-poly copies. Low-poly materials that cannot be one, such as glass and metal, get a set each. Each pair is {low: id, high: [ids]}.
    pub fn textures_bake(&self, fields: TexturesBakeFields) -> Result<TexturesBakeResult> {
        self.command("textures.bake", &fields)
    }

    /// Traces the light and shadow that fall on objects and draws them into one image with a second UV map, as games want it. The colors stay as they are.
    pub fn textures_bake_light(&self, fields: TexturesBakeLightFields) -> Result<TexturesBakeLightResult> {
        self.command("textures.bakeLight", &fields)
    }

    /// Traces the light and shadow that fall on objects and keeps them in the points of their meshes, without an image or a second UV map. Shadows are only as fine as the points. The settings are samples and bounces.
    pub fn textures_bake_point_light(&self, fields: TexturesBakePointLightFields) -> Result<TexturesBakePointLightResult> {
        self.command("textures.bakePointLight", &fields)
    }

    /// Takes baked light away again, from images with their UV map and from points.
    pub fn textures_remove_light(&self, fields: TexturesRemoveLightFields) -> Result<()> {
        self.command("textures.removeLight", &fields).map(|_: Json| ())
    }

    /// Lists the modifiers of an object, first to last.
    pub fn modifiers_list(&self, fields: ModifiersListFields) -> Result<ModifiersListResult> {
        self.command("modifiers.list", &fields)
    }

    /// Adds a modifier to an object.
    pub fn modifier_add(&self, fields: ModifierAddFields) -> Result<ModifierAddResult> {
        self.command("modifier.add", &fields)
    }

    /// Changes a modifier. Settings that are left out stay as they are.
    pub fn modifier_set(&self, fields: ModifierSetFields) -> Result<()> {
        self.command("modifier.set", &fields).map(|_: Json| ())
    }

    /// Moves a modifier to another place in the list.
    pub fn modifier_move(&self, fields: ModifierMoveFields) -> Result<()> {
        self.command("modifier.move", &fields).map(|_: Json| ())
    }

    /// Removes a modifier.
    pub fn modifier_remove(&self, fields: ModifierRemoveFields) -> Result<()> {
        self.command("modifier.remove", &fields).map(|_: Json| ())
    }

    /// Makes a modifier, and those above it, part of the mesh.
    pub fn modifier_apply(&self, fields: ModifierApplyFields) -> Result<ModifierApplyResult> {
        self.command("modifier.apply", &fields)
    }

    /// Lists the geometry nodes of an object.
    pub fn graph_get(&self, fields: GraphGetFields) -> Result<GraphGetResult> {
        self.command("graph.get", &fields)
    }

    /// Turns one geometry node off or on.
    pub fn graph_mute(&self, fields: GraphMuteFields) -> Result<()> {
        self.command("graph.mute", &fields).map(|_: Json| ())
    }

    /// Removes the geometry nodes of an object.
    pub fn graph_clear(&self, fields: GraphClearFields) -> Result<()> {
        self.command("graph.clear", &fields).map(|_: Json| ())
    }
}

/// For `Object::edit`. Rounds or cuts off edges.
#[derive(Clone, Copy, Default)]
pub struct Bevel<'a> {
    pub width: f64,
    pub segments: Option<i64>,
    pub profile: Option<f64>,
    /// smooth, flat, point
    pub corner: Option<&'a str>,
}

impl Fields for Bevel<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("width", &self.width);
        out.optional("segments", &self.segments);
        out.optional("profile", &self.profile);
        out.optional("corner", &self.corner);
    }
}

impl MeshOperation for Bevel<'_> {
    fn name(&self) -> &'static str {
        "bevel"
    }
}

/// For `Object::edit`. Joins two open borders with new faces.
#[derive(Clone, Copy, Default)]
pub struct Bridge {
    pub twist: Option<i64>,
    pub cuts: Option<i64>,
}

impl Fields for Bridge {
    fn write(&self, out: &mut Writer) {
        out.optional("twist", &self.twist);
        out.optional("cuts", &self.cuts);
    }
}

impl MeshOperation for Bridge {
    fn name(&self) -> &'static str {
        "bridge"
    }
}

/// For `Object::edit`. Removes seam marks.
#[derive(Clone, Copy, Default)]
pub struct ClearSeam {}

impl Fields for ClearSeam {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for ClearSeam {
    fn name(&self) -> &'static str {
        "clearSeam"
    }
}

/// For `Object::edit`. Removes sharp marks.
#[derive(Clone, Copy, Default)]
pub struct ClearSharp {}

impl Fields for ClearSharp {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for ClearSharp {
    fn name(&self) -> &'static str {
        "clearSharp"
    }
}

/// For `Object::edit`. Cuts along points on the surface.
#[derive(Clone, Copy, Default)]
pub struct Cut<'a> {
    pub points: &'a [f64],
    pub closed: Option<bool>,
    pub through: Option<bool>,
    pub direction: Option<Vector>,
}

impl Fields for Cut<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("points", &self.points);
        out.optional("closed", &self.closed);
        out.optional("through", &self.through);
        out.optional("direction", &self.direction);
    }
}

impl MeshOperation for Cut<'_> {
    fn name(&self) -> &'static str {
        "cut"
    }
}

/// For `Object::edit`. Deletes parts of the mesh.
#[derive(Clone, Copy, Default)]
pub struct Delete {}

impl Fields for Delete {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for Delete {
    fn name(&self) -> &'static str {
        "delete"
    }
}

/// For `Object::edit`. Removes edges and joins the faces beside them.
#[derive(Clone, Copy, Default)]
pub struct Dissolve {}

impl Fields for Dissolve {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for Dissolve {
    fn name(&self) -> &'static str {
        "dissolve"
    }
}

/// For `Object::edit`. Removes points and joins the faces around them.
#[derive(Clone, Copy, Default)]
pub struct DissolveVertices {}

impl Fields for DissolveVertices {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for DissolveVertices {
    fn name(&self) -> &'static str {
        "dissolveVertices"
    }
}

/// For `Object::edit`. Pulls faces out or pushes them in.
#[derive(Clone, Copy, Default)]
pub struct Extrude {
    pub distance: f64,
    pub individual: Option<bool>,
}

impl Fields for Extrude {
    fn write(&self, out: &mut Writer) {
        out.field("distance", &self.distance);
        out.optional("individual", &self.individual);
    }
}

impl MeshOperation for Extrude {
    fn name(&self) -> &'static str {
        "extrude"
    }
}

/// For `Object::edit`. Closes an open border with a face.
#[derive(Clone, Copy, Default)]
pub struct Fill {}

impl Fields for Fill {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for Fill {
    fn name(&self) -> &'static str {
        "fill"
    }
}

/// For `Object::edit`. Turns faces inside out.
#[derive(Clone, Copy, Default)]
pub struct FlipNormals {}

impl Fields for FlipNormals {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for FlipNormals {
    fn name(&self) -> &'static str {
        "flipNormals"
    }
}

/// For `Object::edit`. Fills one even boundary loop with quads. Span sets the columns (0 fits automatically). Offset turns the grid by edges. Set simple to false for Smooth Boundary Blend.
#[derive(Clone, Copy, Default)]
pub struct GridFill {
    pub span: Option<i64>,
    pub offset: Option<i64>,
    pub simple: Option<bool>,
}

impl Fields for GridFill {
    fn write(&self, out: &mut Writer) {
        out.optional("span", &self.span);
        out.optional("offset", &self.offset);
        out.optional("simple", &self.simple);
    }
}

impl MeshOperation for GridFill {
    fn name(&self) -> &'static str {
        "gridFill"
    }
}

/// For `Object::edit`. Makes smaller faces inside faces. Faces that lie in one plane share a border, or each gets its own with individual.
#[derive(Clone, Copy, Default)]
pub struct Inset {
    pub thickness: f64,
    pub depth: Option<f64>,
    pub individual: Option<bool>,
}

impl Fields for Inset {
    fn write(&self, out: &mut Writer) {
        out.field("thickness", &self.thickness);
        out.optional("depth", &self.depth);
        out.optional("individual", &self.individual);
    }
}

impl MeshOperation for Inset {
    fn name(&self) -> &'static str {
        "inset"
    }
}

/// For `Object::edit`. Adds rings of edges across a strip of faces.
#[derive(Clone, Copy, Default)]
pub struct LoopCut {
    pub count: Option<i64>,
    pub slide: Option<f64>,
}

impl Fields for LoopCut {
    fn write(&self, out: &mut Writer) {
        out.optional("count", &self.count);
        out.optional("slide", &self.slide);
    }
}

impl MeshOperation for LoopCut {
    fn name(&self) -> &'static str {
        "loopCut"
    }
}

/// For `Object::edit`. Marks edges as seams for unwrapping.
#[derive(Clone, Copy, Default)]
pub struct MarkSeam {}

impl Fields for MarkSeam {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for MarkSeam {
    fn name(&self) -> &'static str {
        "markSeam"
    }
}

/// For `Object::edit`. Marks edges as sharp.
#[derive(Clone, Copy, Default)]
pub struct MarkSharp {}

impl Fields for MarkSharp {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for MarkSharp {
    fn name(&self) -> &'static str {
        "markSharp"
    }
}

/// For `Object::edit`. Merges points into one.
#[derive(Clone, Copy, Default)]
pub struct Merge {}

impl Fields for Merge {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for Merge {
    fn name(&self) -> &'static str {
        "merge"
    }
}

/// For `Object::edit`. Splits faces into triangles around their centers.
#[derive(Clone, Copy, Default)]
pub struct Poke {
    pub offset: Option<f64>,
}

impl Fields for Poke {
    fn write(&self, out: &mut Writer) {
        out.optional("offset", &self.offset);
    }
}

impl MeshOperation for Poke {
    fn name(&self) -> &'static str {
        "poke"
    }
}

/// For `Object::edit`. Points all faces outward.
#[derive(Clone, Copy, Default)]
pub struct RecalculateNormals {}

impl Fields for RecalculateNormals {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for RecalculateNormals {
    fn name(&self) -> &'static str {
        "recalculateNormals"
    }
}

/// For `Object::edit`. Turns part of a mesh, in scene space.
#[derive(Clone, Copy, Default)]
pub struct Rotate {
    pub degrees: f64,
    pub axis: Option<Vector>,
    pub pivot: Option<Vector>,
}

impl Fields for Rotate {
    fn write(&self, out: &mut Writer) {
        out.field("degrees", &self.degrees);
        out.optional("axis", &self.axis);
        out.optional("pivot", &self.pivot);
    }
}

impl MeshOperation for Rotate {
    fn name(&self) -> &'static str {
        "rotate"
    }
}

/// For `Object::edit`. Scales part of a mesh, in scene space.
#[derive(Clone, Copy, Default)]
pub struct Scale {
    pub factors: Vector,
    pub pivot: Option<Vector>,
}

impl Fields for Scale {
    fn write(&self, out: &mut Writer) {
        out.field("factors", &self.factors);
        out.optional("pivot", &self.pivot);
    }
}

impl MeshOperation for Scale {
    fn name(&self) -> &'static str {
        "scale"
    }
}

/// For `Object::edit`. Shows faces flat.
#[derive(Clone, Copy, Default)]
pub struct ShadeFlat {}

impl Fields for ShadeFlat {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for ShadeFlat {
    fn name(&self) -> &'static str {
        "shadeFlat"
    }
}

/// For `Object::edit`. Shows faces smooth.
#[derive(Clone, Copy, Default)]
pub struct ShadeSmooth {}

impl Fields for ShadeSmooth {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for ShadeSmooth {
    fn name(&self) -> &'static str {
        "shadeSmooth"
    }
}

/// For `Object::edit`. Moves points along their normals.
#[derive(Clone, Copy, Default)]
pub struct ShrinkFatten {
    pub distance: f64,
}

impl Fields for ShrinkFatten {
    fn write(&self, out: &mut Writer) {
        out.field("distance", &self.distance);
    }
}

impl MeshOperation for ShrinkFatten {
    fn name(&self) -> &'static str {
        "shrinkFatten"
    }
}

/// For `Object::edit`. Evens out points.
#[derive(Clone, Copy, Default)]
pub struct Smooth {
    pub factor: Option<f64>,
    pub iterations: Option<i64>,
}

impl Fields for Smooth {
    fn write(&self, out: &mut Writer) {
        out.optional("factor", &self.factor);
        out.optional("iterations", &self.iterations);
    }
}

impl MeshOperation for Smooth {
    fn name(&self) -> &'static str {
        "smooth"
    }
}

/// For `Object::edit`. Moves points toward a sphere.
#[derive(Clone, Copy, Default)]
pub struct Sphere {
    pub factor: Option<f64>,
}

impl Fields for Sphere {
    fn write(&self, out: &mut Writer) {
        out.optional("factor", &self.factor);
    }
}

impl MeshOperation for Sphere {
    fn name(&self) -> &'static str {
        "sphere"
    }
}

/// For `Object::edit`. Sweeps faces around an axis.
#[derive(Clone, Copy, Default)]
pub struct Spin<'a> {
    /// x, y, z
    pub axis: Option<&'a str>,
    pub degrees: Option<f64>,
    pub steps: Option<i64>,
}

impl Fields for Spin<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("axis", &self.axis);
        out.optional("degrees", &self.degrees);
        out.optional("steps", &self.steps);
    }
}

impl MeshOperation for Spin<'_> {
    fn name(&self) -> &'static str {
        "spin"
    }
}

/// For `Object::edit`. Separates the faces along edges.
#[derive(Clone, Copy, Default)]
pub struct Split {}

impl Fields for Split {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for Split {
    fn name(&self) -> &'static str {
        "split"
    }
}

/// For `Object::edit`. Divides faces into smaller ones.
#[derive(Clone, Copy, Default)]
pub struct Subdivide {
    pub cuts: Option<i64>,
}

impl Fields for Subdivide {
    fn write(&self, out: &mut Writer) {
        out.optional("cuts", &self.cuts);
    }
}

impl MeshOperation for Subdivide {
    fn name(&self) -> &'static str {
        "subdivide"
    }
}

/// For `Object::edit`. Moves part of a mesh, in scene space.
#[derive(Clone, Copy, Default)]
pub struct Translate {
    pub offset: Vector,
    pub pivot: Option<Vector>,
}

impl Fields for Translate {
    fn write(&self, out: &mut Writer) {
        out.field("offset", &self.offset);
        out.optional("pivot", &self.pivot);
    }
}

impl MeshOperation for Translate {
    fn name(&self) -> &'static str {
        "translate"
    }
}

/// For `Object::edit`. Splits faces into triangles.
#[derive(Clone, Copy, Default)]
pub struct Triangulate {}

impl Fields for Triangulate {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for Triangulate {
    fn name(&self) -> &'static str {
        "triangulate"
    }
}

/// For `Object::edit`. Projects texture coordinates onto faces.
#[derive(Clone, Copy, Default)]
pub struct UVProject<'a> {
    /// planar, box, cylindrical
    pub method: Option<&'a str>,
    pub scale: Option<f64>,
    /// x, y, z
    pub axis: Option<&'a str>,
}

impl Fields for UVProject<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("method", &self.method);
        out.optional("scale", &self.scale);
        out.optional("axis", &self.axis);
    }
}

impl MeshOperation for UVProject<'_> {
    fn name(&self) -> &'static str {
        "uvProject"
    }
}

/// For `Object::edit`. Unwraps texture coordinates.
#[derive(Clone, Copy, Default)]
pub struct UVUnwrap {
    pub angle_degrees: Option<f64>,
    pub texture_size: Option<i64>,
    pub padding_pixels: Option<i64>,
}

impl Fields for UVUnwrap {
    fn write(&self, out: &mut Writer) {
        out.optional("angleDegrees", &self.angle_degrees);
        out.optional("textureSize", &self.texture_size);
        out.optional("paddingPixels", &self.padding_pixels);
    }
}

impl MeshOperation for UVUnwrap {
    fn name(&self) -> &'static str {
        "uvUnwrap"
    }
}

/// For `Object::edit`. Merges points that are close together.
#[derive(Clone, Copy, Default)]
pub struct Weld {
    pub distance: Option<f64>,
}

impl Fields for Weld {
    fn write(&self, out: &mut Writer) {
        out.optional("distance", &self.distance);
    }
}

impl MeshOperation for Weld {
    fn name(&self) -> &'static str {
        "weld"
    }
}

/// For `Object::edit`. Cut the points off, or round them.
#[derive(Clone, Copy, Default)]
pub struct BevelVertices<'a> {
    pub width: Option<f64>,
    pub segments: Option<i64>,
    pub profile: Option<f64>,
    /// smooth, flat
    pub corner: Option<&'a str>,
}

impl Fields for BevelVertices<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("width", &self.width);
        out.optional("segments", &self.segments);
        out.optional("profile", &self.profile);
        out.optional("corner", &self.corner);
    }
}

impl MeshOperation for BevelVertices<'_> {
    fn name(&self) -> &'static str {
        "bevelVertices"
    }
}

/// For `Object::edit`. Tear the surface open along the edges, or at the points.
#[derive(Clone, Copy, Default)]
pub struct Rip {
    pub distance: Option<f64>,
    pub direction: Option<i64>,
    pub fill: Option<bool>,
}

impl Fields for Rip {
    fn write(&self, out: &mut Writer) {
        out.optional("distance", &self.distance);
        out.optional("direction", &self.direction);
        out.optional("fill", &self.fill);
    }
}

impl MeshOperation for Rip {
    fn name(&self) -> &'static str {
        "rip"
    }
}

/// For `Object::edit`. Shrink each connected group of edges or faces to one point.
#[derive(Clone, Copy, Default)]
pub struct Collapse {}

impl Fields for Collapse {
    fn write(&self, _: &mut Writer) {}
}

impl MeshOperation for Collapse {
    fn name(&self) -> &'static str {
        "collapse"
    }
}

/// For `Object::edit`. Remove edge loops and join the faces on both sides.
#[derive(Clone, Copy, Default)]
pub struct DeleteLoop {
    pub whole: Option<bool>,
}

impl Fields for DeleteLoop {
    fn write(&self, out: &mut Writer) {
        out.optional("whole", &self.whole);
    }
}

impl MeshOperation for DeleteLoop {
    fn name(&self) -> &'static str {
        "deleteLoop"
    }
}

/// For `Object::edit`. Remove edges and points where the surface is nearly flat.
#[derive(Clone, Copy, Default)]
pub struct DissolveFlat {
    pub angle: Option<f64>,
    pub keep_borders: Option<bool>,
}

impl Fields for DissolveFlat {
    fn write(&self, out: &mut Writer) {
        out.optional("angle", &self.angle);
        out.optional("keepBorders", &self.keep_borders);
    }
}

impl MeshOperation for DissolveFlat {
    fn name(&self) -> &'static str {
        "dissolveFlat"
    }
}

/// For `Object::edit`. Pair adjoining triangles into quads.
#[derive(Clone, Copy, Default)]
pub struct TrianglesToQuads {
    pub face_angle: Option<f64>,
    pub shape_angle: Option<f64>,
    pub compare_uvs: Option<bool>,
    pub compare_colors: Option<bool>,
    pub compare_seams: Option<bool>,
    pub compare_sharp: Option<bool>,
    pub compare_materials: Option<bool>,
}

impl Fields for TrianglesToQuads {
    fn write(&self, out: &mut Writer) {
        out.optional("faceAngle", &self.face_angle);
        out.optional("shapeAngle", &self.shape_angle);
        out.optional("compareUVs", &self.compare_uvs);
        out.optional("compareColors", &self.compare_colors);
        out.optional("compareSeams", &self.compare_seams);
        out.optional("compareSharp", &self.compare_sharp);
        out.optional("compareMaterials", &self.compare_materials);
    }
}

impl MeshOperation for TrianglesToQuads {
    fn name(&self) -> &'static str {
        "trianglesToQuads"
    }
}

/// For `Object::edit`. Undo even subdivision to get a coarser mesh.
#[derive(Clone, Copy, Default)]
pub struct ReduceSubdivision {
    pub levels: Option<i64>,
}

impl Fields for ReduceSubdivision {
    fn write(&self, out: &mut Writer) {
        out.optional("levels", &self.levels);
    }
}

impl MeshOperation for ReduceSubdivision {
    fn name(&self) -> &'static str {
        "reduceSubdivision"
    }
}

/// For `Object::edit`. Move the selection the same distance away from its center, or toward it.
#[derive(Clone, Copy, Default)]
pub struct PushPull {
    pub distance: Option<f64>,
}

impl Fields for PushPull {
    fn write(&self, out: &mut Writer) {
        out.optional("distance", &self.distance);
    }
}

impl MeshOperation for PushPull {
    fn name(&self) -> &'static str {
        "pushPull"
    }
}

/// For `Object::edit`. Slant the selection along one axis.
#[derive(Clone, Copy, Default)]
pub struct Shear<'a> {
    pub angle: Option<f64>,
    /// x, y, z
    pub axis: Option<&'a str>,
    /// x, y, z
    pub across: Option<&'a str>,
}

impl Fields for Shear<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("angle", &self.angle);
        out.optional("axis", &self.axis);
        out.optional("across", &self.across);
    }
}

impl MeshOperation for Shear<'_> {
    fn name(&self) -> &'static str {
        "shear"
    }
}

/// For `Object::edit`. Add an edge loop on both sides of the edges.
#[derive(Clone, Copy, Default)]
pub struct OffsetEdgeLoops {
    pub width: Option<f64>,
}

impl Fields for OffsetEdgeLoops {
    fn write(&self, out: &mut Writer) {
        out.optional("width", &self.width);
    }
}

impl MeshOperation for OffsetEdgeLoops {
    fn name(&self) -> &'static str {
        "offsetEdgeLoops"
    }
}

/// For `Object::edit`. Turn the faces into a panel with thickness.
#[derive(Clone, Copy, Default)]
pub struct SolidifyFaces {
    pub thickness: Option<f64>,
}

impl Fields for SolidifyFaces {
    fn write(&self, out: &mut Writer) {
        out.optional("thickness", &self.thickness);
    }
}

impl MeshOperation for SolidifyFaces {
    fn name(&self) -> &'static str {
        "solidifyFaces"
    }
}

/// For `Object::edit`. Turn the faces into bars along their edges.
#[derive(Clone, Copy, Default)]
pub struct WireframeFaces {
    pub width: Option<f64>,
    pub thickness: Option<f64>,
}

impl Fields for WireframeFaces {
    fn write(&self, out: &mut Writer) {
        out.optional("width", &self.width);
        out.optional("thickness", &self.thickness);
    }
}

impl MeshOperation for WireframeFaces {
    fn name(&self) -> &'static str {
        "wireframeFaces"
    }
}

/// For `Object::edit`. Cut the faces where they cross the rest of the mesh, or join the two.
#[derive(Clone, Copy, Default)]
pub struct Intersect<'a> {
    /// cut, combine, subtract, keep overlap
    pub keep: Option<&'a str>,
    pub within: Option<bool>,
    pub separate: Option<bool>,
}

impl Fields for Intersect<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("keep", &self.keep);
        out.optional("within", &self.within);
        out.optional("separate", &self.separate);
    }
}

impl MeshOperation for Intersect<'_> {
    fn name(&self) -> &'static str {
        "intersect"
    }
}

/// For `Object::add_modifier`. Repeats the object.
#[derive(Clone, Copy, Default)]
pub struct ArrayModifier {
    pub count: Option<i64>,
    pub offset: Option<Vector>,
    pub rotation_degrees: Option<Vector>,
    pub scale: Option<Vector>,
}

impl Fields for ArrayModifier {
    fn write(&self, out: &mut Writer) {
        out.optional("count", &self.count);
        out.optional("offset", &self.offset);
        out.optional("rotationDegrees", &self.rotation_degrees);
        out.optional("scale", &self.scale);
    }
}

impl ModifierKind for ArrayModifier {
    fn name(&self) -> &'static str {
        "array"
    }
}

/// For `Object::add_modifier`. Rounds edges or corners.
#[derive(Clone, Copy, Default)]
pub struct BevelModifier<'a> {
    pub width: Option<f64>,
    pub segments: Option<i64>,
    /// all, angle, sharp, weight
    pub filter: Option<&'a str>,
    pub angle_degrees: Option<f64>,
    pub points: Option<bool>,
    pub profile: Option<f64>,
    /// smooth, flat, point
    pub corner: Option<&'a str>,
    pub earlier_corners: Option<bool>,
}

impl Fields for BevelModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("width", &self.width);
        out.optional("segments", &self.segments);
        out.optional("filter", &self.filter);
        out.optional("angleDegrees", &self.angle_degrees);
        out.optional("points", &self.points);
        out.optional("profile", &self.profile);
        out.optional("corner", &self.corner);
        out.optional("earlierCorners", &self.earlier_corners);
    }
}

impl ModifierKind for BevelModifier<'_> {
    fn name(&self) -> &'static str {
        "bevel"
    }
}

/// For `Object::add_modifier`. Builds a round body around the edges.
#[derive(Clone, Copy, Default)]
pub struct BodyModifier {
    pub radius: Option<f64>,
    pub detail: Option<i64>,
    pub smoothing: Option<i64>,
}

impl Fields for BodyModifier {
    fn write(&self, out: &mut Writer) {
        out.optional("radius", &self.radius);
        out.optional("detail", &self.detail);
        out.optional("smoothing", &self.smoothing);
    }
}

impl ModifierKind for BodyModifier {
    fn name(&self) -> &'static str {
        "body"
    }
}

/// For `Object::add_modifier`. Adds, cuts out or keeps the overlap with another object.
#[derive(Clone, Copy, Default)]
pub struct BooleanModifier<'a> {
    pub target_object: &'a str,
    /// union, difference, intersection
    pub boolean_op: Option<&'a str>,
}

impl Fields for BooleanModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("targetObject", &self.target_object);
        out.optional("booleanOp", &self.boolean_op);
    }
}

impl ModifierKind for BooleanModifier<'_> {
    fn name(&self) -> &'static str {
        "boolean"
    }
}

/// For `Object::add_modifier`. Lets the faces appear one after another.
#[derive(Clone, Copy, Default)]
pub struct BuildModifier<'a> {
    pub progress: Option<f64>,
    pub seconds: Option<f64>,
    pub start: Option<f64>,
    /// rise, scatter, asMade
    pub order: Option<&'a str>,
    /// x, y, z
    pub axis: Option<&'a str>,
    pub reversed: Option<bool>,
    pub whole_parts: Option<bool>,
    pub seed: Option<i64>,
}

impl Fields for BuildModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("progress", &self.progress);
        out.optional("seconds", &self.seconds);
        out.optional("start", &self.start);
        out.optional("order", &self.order);
        out.optional("axis", &self.axis);
        out.optional("reversed", &self.reversed);
        out.optional("wholeParts", &self.whole_parts);
        out.optional("seed", &self.seed);
    }
}

impl ModifierKind for BuildModifier<'_> {
    fn name(&self) -> &'static str {
        "build"
    }
}

/// For `Object::add_modifier`. Bends the object along a curve.
#[derive(Clone, Copy, Default)]
pub struct CurveModifier<'a> {
    pub target_object: &'a str,
    /// x, y, z
    pub axis: Option<&'a str>,
    pub curve_offset: Option<f64>,
    pub roll_degrees: Option<f64>,
    pub stretch: Option<bool>,
}

impl Fields for CurveModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("targetObject", &self.target_object);
        out.optional("axis", &self.axis);
        out.optional("curveOffset", &self.curve_offset);
        out.optional("rollDegrees", &self.roll_degrees);
        out.optional("stretch", &self.stretch);
    }
}

impl ModifierKind for CurveModifier<'_> {
    fn name(&self) -> &'static str {
        "curve"
    }
}

/// For `Object::add_modifier`. Repeats the object along a curve.
#[derive(Clone, Copy, Default)]
pub struct CurveArrayModifier<'a> {
    pub target_object: &'a str,
    /// x, y, z
    pub axis: Option<&'a str>,
    /// count, distance, fit
    pub spacing: Option<&'a str>,
    pub count: Option<i64>,
    pub distance: Option<f64>,
    pub gap: Option<f64>,
    pub curve_offset: Option<f64>,
    pub roll_degrees: Option<f64>,
}

impl Fields for CurveArrayModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("targetObject", &self.target_object);
        out.optional("axis", &self.axis);
        out.optional("spacing", &self.spacing);
        out.optional("count", &self.count);
        out.optional("distance", &self.distance);
        out.optional("gap", &self.gap);
        out.optional("curveOffset", &self.curve_offset);
        out.optional("rollDegrees", &self.roll_degrees);
    }
}

impl ModifierKind for CurveArrayModifier<'_> {
    fn name(&self) -> &'static str {
        "curveArray"
    }
}

/// For `Object::add_modifier`. Reduces the number of faces.
#[derive(Clone, Copy, Default)]
pub struct DecimateModifier {
    pub ratio: Option<f64>,
    pub preserve_boundaries: Option<bool>,
}

impl Fields for DecimateModifier {
    fn write(&self, out: &mut Writer) {
        out.optional("ratio", &self.ratio);
        out.optional("preserveBoundaries", &self.preserve_boundaries);
    }
}

impl ModifierKind for DecimateModifier {
    fn name(&self) -> &'static str {
        "decimate"
    }
}

/// For `Object::add_modifier`. Roughens the surface with noise.
#[derive(Clone, Copy, Default)]
pub struct DisplaceModifier {
    pub strength: Option<f64>,
    pub noise_scale: Option<f64>,
    pub octaves: Option<i64>,
    pub seed: Option<i64>,
}

impl Fields for DisplaceModifier {
    fn write(&self, out: &mut Writer) {
        out.optional("strength", &self.strength);
        out.optional("noiseScale", &self.noise_scale);
        out.optional("octaves", &self.octaves);
        out.optional("seed", &self.seed);
    }
}

impl ModifierKind for DisplaceModifier {
    fn name(&self) -> &'static str {
        "displace"
    }
}

/// For `Object::add_modifier`. Moves with another object, such as clothing with a body.
#[derive(Clone, Copy, Default)]
pub struct FollowModifier<'a> {
    pub target_object: Option<&'a str>,
    /// surface, cage, object
    pub manner: Option<&'a str>,
    pub smoothing: Option<i64>,
    pub strength: Option<f64>,
    pub reach: Option<f64>,
    pub fit: Option<&'a str>,
}

impl Fields for FollowModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("targetObject", &self.target_object);
        out.optional("manner", &self.manner);
        out.optional("smoothing", &self.smoothing);
        out.optional("strength", &self.strength);
        out.optional("reach", &self.reach);
        out.optional("fit", &self.fit);
    }
}

impl ModifierKind for FollowModifier<'_> {
    fn name(&self) -> &'static str {
        "follow"
    }
}

/// For `Object::add_modifier`. Leaves out part of the mesh.
#[derive(Clone, Copy, Default)]
pub struct HideModifier {}

impl Fields for HideModifier {
    fn write(&self, _: &mut Writer) {}
}

impl ModifierKind for HideModifier {
    fn name(&self) -> &'static str {
        "hide"
    }
}

/// For `Object::add_modifier`. Mirrors the object.
#[derive(Clone, Copy, Default)]
pub struct MirrorModifier<'a> {
    /// x, y, z
    pub axis: Option<&'a str>,
    pub weld_center: Option<bool>,
    pub weld_tolerance: Option<f64>,
    pub bisect: Option<bool>,
}

impl Fields for MirrorModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("axis", &self.axis);
        out.optional("weldCenter", &self.weld_center);
        out.optional("weldTolerance", &self.weld_tolerance);
        out.optional("bisect", &self.bisect);
    }
}

impl ModifierKind for MirrorModifier<'_> {
    fn name(&self) -> &'static str {
        "mirror"
    }
}

/// For `Object::add_modifier`. Places pictures on the object as a projector would.
#[derive(Clone, Copy, Default)]
pub struct ProjectModifier<'a> {
    pub source: Option<&'a str>,
    pub width: Option<f64>,
    pub aspect: Option<f64>,
    pub roll: Option<f64>,
    pub uv_layer: Option<i64>,
}

impl Fields for ProjectModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("source", &self.source);
        out.optional("width", &self.width);
        out.optional("aspect", &self.aspect);
        out.optional("roll", &self.roll);
        out.optional("uvLayer", &self.uv_layer);
    }
}

impl ModifierKind for ProjectModifier<'_> {
    fn name(&self) -> &'static str {
        "project"
    }
}

/// For `Object::add_modifier`. Raises the surface by the brightness of a picture.
#[derive(Clone, Copy, Default)]
pub struct ReliefModifier<'a> {
    pub image: Option<&'a str>,
    pub height: Option<f64>,
    pub level: Option<f64>,
    pub repeats: Option<f64>,
    /// outward, x, y, z
    pub direction: Option<&'a str>,
    pub uv_layer: Option<i64>,
}

impl Fields for ReliefModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("image", &self.image);
        out.optional("height", &self.height);
        out.optional("level", &self.level);
        out.optional("repeats", &self.repeats);
        out.optional("direction", &self.direction);
        out.optional("uvLayer", &self.uv_layer);
    }
}

impl ModifierKind for ReliefModifier<'_> {
    fn name(&self) -> &'static str {
        "relief"
    }
}

/// For `Object::add_modifier`. Rebuilds the surface with even faces.
#[derive(Clone, Copy, Default)]
pub struct RemeshModifier {
    pub voxel_size: Option<f64>,
    pub max_resolution: Option<i64>,
}

impl Fields for RemeshModifier {
    fn write(&self, out: &mut Writer) {
        out.optional("voxelSize", &self.voxel_size);
        out.optional("maxResolution", &self.max_resolution);
    }
}

impl ModifierKind for RemeshModifier {
    fn name(&self) -> &'static str {
        "remesh"
    }
}

/// For `Object::add_modifier`. Sweeps the object around an axis.
#[derive(Clone, Copy, Default)]
pub struct ScrewModifier<'a> {
    pub angle_degrees: Option<f64>,
    pub steps: Option<i64>,
    pub screw_offset: Option<f64>,
    /// x, y, z
    pub axis: Option<&'a str>,
}

impl Fields for ScrewModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("angleDegrees", &self.angle_degrees);
        out.optional("steps", &self.steps);
        out.optional("screwOffset", &self.screw_offset);
        out.optional("axis", &self.axis);
    }
}

impl ModifierKind for ScrewModifier<'_> {
    fn name(&self) -> &'static str {
        "screw"
    }
}

/// For `Object::add_modifier`. Pulls the object onto another surface.
#[derive(Clone, Copy, Default)]
pub struct ShrinkwrapModifier<'a> {
    pub target_object: &'a str,
    /// x, y, z, none
    pub axis: Option<&'a str>,
    pub negative_direction: Option<bool>,
    pub bidirectional: Option<bool>,
    pub surface_offset: Option<f64>,
    pub max_distance: Option<f64>,
    pub strength: Option<f64>,
}

impl Fields for ShrinkwrapModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("targetObject", &self.target_object);
        out.optional("axis", &self.axis);
        out.optional("negativeDirection", &self.negative_direction);
        out.optional("bidirectional", &self.bidirectional);
        out.optional("surfaceOffset", &self.surface_offset);
        out.optional("maxDistance", &self.max_distance);
        out.optional("strength", &self.strength);
    }
}

impl ModifierKind for ShrinkwrapModifier<'_> {
    fn name(&self) -> &'static str {
        "shrinkwrap"
    }
}

/// For `Object::add_modifier`. Twists, bends or tapers the object.
#[derive(Clone, Copy, Default)]
pub struct SimpleDeformModifier<'a> {
    /// twist, bend, taper
    pub deform_mode: Option<&'a str>,
    /// x, y, z
    pub axis: Option<&'a str>,
    pub angle_degrees: Option<f64>,
    pub factor: Option<f64>,
}

impl Fields for SimpleDeformModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("deformMode", &self.deform_mode);
        out.optional("axis", &self.axis);
        out.optional("angleDegrees", &self.angle_degrees);
        out.optional("factor", &self.factor);
    }
}

impl ModifierKind for SimpleDeformModifier<'_> {
    fn name(&self) -> &'static str {
        "simpleDeform"
    }
}

/// For `Object::add_modifier`. Evens out the surface.
#[derive(Clone, Copy, Default)]
pub struct SmoothModifier {
    pub factor: Option<f64>,
    pub iterations: Option<i64>,
}

impl Fields for SmoothModifier {
    fn write(&self, out: &mut Writer) {
        out.optional("factor", &self.factor);
        out.optional("iterations", &self.iterations);
    }
}

impl ModifierKind for SmoothModifier {
    fn name(&self) -> &'static str {
        "smooth"
    }
}

/// For `Object::add_modifier`. Gives thin surfaces a thickness.
#[derive(Clone, Copy, Default)]
pub struct SolidifyModifier {
    pub thickness: Option<f64>,
    pub offset: Option<f64>,
    pub create_rim: Option<bool>,
}

impl Fields for SolidifyModifier {
    fn write(&self, out: &mut Writer) {
        out.optional("thickness", &self.thickness);
        out.optional("offset", &self.offset);
        out.optional("createRim", &self.create_rim);
    }
}

impl ModifierKind for SolidifyModifier {
    fn name(&self) -> &'static str {
        "solidify"
    }
}

/// For `Object::add_modifier`. Bends the object between two others, like a cable.
#[derive(Clone, Copy, Default)]
pub struct SpanModifier<'a> {
    pub from_: Option<&'a str>,
    pub to: Option<&'a str>,
    /// x, y, z
    pub axis: Option<&'a str>,
    /// -Z, +Z, +X, -X, +Y, -Y
    pub leaving: Option<&'a str>,
    /// -Z, +Z, +X, -X, +Y, -Y
    pub arriving: Option<&'a str>,
    pub stretch: Option<bool>,
    pub bend: Option<f64>,
    pub sag: Option<f64>,
    pub roll: Option<f64>,
}

impl Fields for SpanModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("from", &self.from_);
        out.optional("to", &self.to);
        out.optional("axis", &self.axis);
        out.optional("leaving", &self.leaving);
        out.optional("arriving", &self.arriving);
        out.optional("stretch", &self.stretch);
        out.optional("bend", &self.bend);
        out.optional("sag", &self.sag);
        out.optional("roll", &self.roll);
    }
}

impl ModifierKind for SpanModifier<'_> {
    fn name(&self) -> &'static str {
        "span"
    }
}

/// For `Object::add_modifier`. Makes the surface smooth and round.
#[derive(Clone, Copy, Default)]
pub struct SubdivideModifier {
    pub levels: Option<i64>,
    pub viewport_levels: Option<i64>,
    pub preserve_boundaries: Option<bool>,
    pub pin_boundary_corners: Option<bool>,
}

impl Fields for SubdivideModifier {
    fn write(&self, out: &mut Writer) {
        out.optional("levels", &self.levels);
        out.optional("viewportLevels", &self.viewport_levels);
        out.optional("preserveBoundaries", &self.preserve_boundaries);
        out.optional("pinBoundaryCorners", &self.pin_boundary_corners);
    }
}

impl ModifierKind for SubdivideModifier {
    fn name(&self) -> &'static str {
        "subdivide"
    }
}

/// For `Object::add_modifier`. Copies surface data from another object.
#[derive(Clone, Copy, Default)]
pub struct TransferModifier<'a> {
    pub target_object: &'a str,
    /// uv, mask, normal, materialSlot
    pub transfer_channel: Option<&'a str>,
    pub max_distance: Option<f64>,
}

impl Fields for TransferModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.field("targetObject", &self.target_object);
        out.optional("transferChannel", &self.transfer_channel);
        out.optional("maxDistance", &self.max_distance);
    }
}

impl ModifierKind for TransferModifier<'_> {
    fn name(&self) -> &'static str {
        "transfer"
    }
}

/// For `Object::add_modifier`. Splits faces into triangles.
#[derive(Clone, Copy, Default)]
pub struct TriangulateModifier {}

impl Fields for TriangulateModifier {
    fn write(&self, _: &mut Writer) {}
}

impl ModifierKind for TriangulateModifier {
    fn name(&self) -> &'static str {
        "triangulate"
    }
}

/// For `Object::add_modifier`. Makes waves or ripples that move with time.
#[derive(Clone, Copy, Default)]
pub struct WavesModifier<'a> {
    /// rows, rings
    pub shape: Option<&'a str>,
    /// x, y, z
    pub up: Option<&'a str>,
    pub center: Option<&'a str>,
    pub height: Option<f64>,
    pub length: Option<f64>,
    pub speed: Option<f64>,
    pub shift: Option<f64>,
    pub angle: Option<f64>,
    pub fade: Option<f64>,
}

impl Fields for WavesModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("shape", &self.shape);
        out.optional("up", &self.up);
        out.optional("center", &self.center);
        out.optional("height", &self.height);
        out.optional("length", &self.length);
        out.optional("speed", &self.speed);
        out.optional("shift", &self.shift);
        out.optional("angle", &self.angle);
        out.optional("fade", &self.fade);
    }
}

impl ModifierKind for WavesModifier<'_> {
    fn name(&self) -> &'static str {
        "waves"
    }
}

/// For `Object::add_modifier`. Improves shading on large flat faces.
#[derive(Clone, Copy, Default)]
pub struct WeightedNormalModifier<'a> {
    /// faceArea, cornerAngle, faceAreaAndAngle
    pub normal_mode: Option<&'a str>,
    pub normal_weight: Option<f64>,
    pub normal_threshold: Option<f64>,
    pub keep_sharp: Option<bool>,
}

impl Fields for WeightedNormalModifier<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("normalMode", &self.normal_mode);
        out.optional("normalWeight", &self.normal_weight);
        out.optional("normalThreshold", &self.normal_threshold);
        out.optional("keepSharp", &self.keep_sharp);
    }
}

impl ModifierKind for WeightedNormalModifier<'_> {
    fn name(&self) -> &'static str {
        "weightedNormal"
    }
}

/// For `Object::add_modifier`. Merges points that are close together.
#[derive(Clone, Copy, Default)]
pub struct WeldModifier {
    pub weld_tolerance: Option<f64>,
    pub connected_only: Option<bool>,
}

impl Fields for WeldModifier {
    fn write(&self, out: &mut Writer) {
        out.optional("weldTolerance", &self.weld_tolerance);
        out.optional("connectedOnly", &self.connected_only);
    }
}

impl ModifierKind for WeldModifier {
    fn name(&self) -> &'static str {
        "weld"
    }
}

/// For `Object::add_modifier`. Turns edges into thin bars.
#[derive(Clone, Copy, Default)]
pub struct WireframeModifier {
    pub thickness: Option<f64>,
    pub replace_original: Option<bool>,
}

impl Fields for WireframeModifier {
    fn write(&self, out: &mut Writer) {
        out.optional("thickness", &self.thickness);
        out.optional("replaceOriginal", &self.replace_original);
    }
}

impl ModifierKind for WireframeModifier {
    fn name(&self) -> &'static str {
        "wireframe"
    }
}

/// Describes a surface. Settings that are left out keep their values.
#[derive(Clone, Copy, Default)]
pub struct MaterialSettings<'a> {
    pub base_color: Option<Color>,
    pub metallic: Option<f64>,
    pub roughness: Option<f64>,
    pub normal_scale: Option<f64>,
    pub occlusion_strength: Option<f64>,
    pub emissive: Option<Vector>,
    pub double_sided: Option<bool>,
    pub clearcoat: Option<f64>,
    pub clearcoat_roughness: Option<f64>,
    pub sheen_color: Option<Vector>,
    pub sheen_roughness: Option<f64>,
    pub transmission: Option<f64>,
    pub ior: Option<f64>,
    pub tint_depth: Option<f64>,
    pub soft_edges: Option<f64>,
    pub dispersion: Option<f64>,
    pub iridescence: Option<f64>,
    pub iridescence_thickness_nm: Option<f64>,
    pub surface_pattern: Option<&'a str>,
    pub pattern_scale: Option<f64>,
    pub subsurface: Option<f64>,
    pub subsurface_color: Option<Vector>,
    pub skin_radius_mm: Option<Vector>,
    pub skin_mask: Option<bool>,
    pub skin_detail: Option<f64>,
    /// opaque, mask, blend
    pub alpha_mode: Option<&'a str>,
    pub alpha_cutoff: Option<f64>,
}

impl Fields for MaterialSettings<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("baseColor", &self.base_color);
        out.optional("metallic", &self.metallic);
        out.optional("roughness", &self.roughness);
        out.optional("normalScale", &self.normal_scale);
        out.optional("occlusionStrength", &self.occlusion_strength);
        out.optional("emissive", &self.emissive);
        out.optional("doubleSided", &self.double_sided);
        out.optional("clearcoat", &self.clearcoat);
        out.optional("clearcoatRoughness", &self.clearcoat_roughness);
        out.optional("sheenColor", &self.sheen_color);
        out.optional("sheenRoughness", &self.sheen_roughness);
        out.optional("transmission", &self.transmission);
        out.optional("ior", &self.ior);
        out.optional("tintDepth", &self.tint_depth);
        out.optional("softEdges", &self.soft_edges);
        out.optional("dispersion", &self.dispersion);
        out.optional("iridescence", &self.iridescence);
        out.optional("iridescenceThicknessNM", &self.iridescence_thickness_nm);
        out.optional("surfacePattern", &self.surface_pattern);
        out.optional("patternScale", &self.pattern_scale);
        out.optional("subsurface", &self.subsurface);
        out.optional("subsurfaceColor", &self.subsurface_color);
        out.optional("skinRadiusMM", &self.skin_radius_mm);
        out.optional("skinMask", &self.skin_mask);
        out.optional("skinDetail", &self.skin_detail);
        out.optional("alphaMode", &self.alpha_mode);
        out.optional("alphaCutoff", &self.alpha_cutoff);
    }
}

/// Describes how a texture lies on a surface.
#[derive(Clone, Copy, Default)]
pub struct TextureSettings<'a> {
    /// repeat, clampToEdge, mirroredRepeat
    pub wrap: Option<&'a str>,
    /// nearest, linear
    pub filter: Option<&'a str>,
}

impl Fields for TextureSettings<'_> {
    fn write(&self, out: &mut Writer) {
        out.optional("wrap", &self.wrap);
        out.optional("filter", &self.filter);
    }
}

/// Describes a light. Settings that are left out keep their values.
#[derive(Clone, Copy, Default)]
pub struct LightSettings {
    pub color: Option<Vector>,
    pub intensity: Option<f64>,
    pub range: Option<f64>,
    pub casts_shadows: Option<bool>,
    pub inner_cone: Option<f64>,
    pub outer_cone: Option<f64>,
    pub width: Option<f64>,
    pub height: Option<f64>,
}

impl Fields for LightSettings {
    fn write(&self, out: &mut Writer) {
        out.optional("color", &self.color);
        out.optional("intensity", &self.intensity);
        out.optional("range", &self.range);
        out.optional("castsShadows", &self.casts_shadows);
        out.optional("innerCone", &self.inner_cone);
        out.optional("outerCone", &self.outer_cone);
        out.optional("width", &self.width);
        out.optional("height", &self.height);
    }
}

/// Describes a camera. Settings that are left out keep their values.
#[derive(Clone, Copy, Default)]
pub struct CameraSettings {
    pub focal_length: Option<f64>,
    pub orthographic_width: Option<f64>,
    pub sensor_width: Option<f64>,
    pub sensor_height: Option<f64>,
    pub shift_right: Option<f64>,
    pub shift_up: Option<f64>,
    pub squeeze: Option<f64>,
    pub blur: Option<bool>,
    pub f_stop: Option<f64>,
}

impl Fields for CameraSettings {
    fn write(&self, out: &mut Writer) {
        out.optional("focalLength", &self.focal_length);
        out.optional("orthographicWidth", &self.orthographic_width);
        out.optional("sensorWidth", &self.sensor_width);
        out.optional("sensorHeight", &self.sensor_height);
        out.optional("shiftRight", &self.shift_right);
        out.optional("shiftUp", &self.shift_up);
        out.optional("squeeze", &self.squeeze);
        out.optional("blur", &self.blur);
        out.optional("fStop", &self.f_stop);
    }
}
