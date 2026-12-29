// Written by Scripts/scripting/generate.py from Schemas/scripting-v1.json. Do not edit.
import { type Color, decode, type Geometry, type Json, named, newID, only, pack, pages, type Parts, type Place, type Quaternion, Session, unpack, type Vector } from "./connection.ts";

export const protocol = 1;
/** What a script can ask for. Ask only for what it needs. */
export type Permission = "document.read" | "document.edit" | "mesh.read" | "mesh.edit" | "material.read" | "material.edit" | "modifier.read" | "modifier.edit" | "tools.run";

export type ErrorCode = "invalid_request" | "unsupported_protocol" | "unknown_command" | "invalid_command" | "not_permitted" | "limit_exceeded" | "project_changed" | "cancelled";

/** One from a list, with its name. */
export type Named<T> = T & { readonly name: string };

/** What capabilities returns. */
export interface CapabilitiesResult {
  operations: string[];
  properties: string[];
  meshOperations: string[];
  modifiers: string[];
  limits: Json;
  geometry: Json;
  events: string[];
}

/** The fields of objects.list. */
export interface ObjectsListFields {
  offset?: number;
  count?: number;
}

/** What objects.list returns. */
export interface ObjectsListResult {
  total: number;
  objects: Json[];
}

/** The fields of object.get. */
export interface ObjectGetFields {
  id: string;
}

/** What object.get returns. */
export interface ObjectGetResult {
  id: string;
  name: string;
  translation: Vector;
  rotation: Quaternion;
  degrees: Vector;
  scale: Vector;
  visible: boolean;
  meshID?: string;
  parentID?: string;
}

/** The fields of object.add. */
export interface ObjectAddFields {
  id: string;
  meshID: string;
  name: string;
  primitive: "cube" | "plane" | "sphere" | "cylinder" | "cone" | "torus" | "circle" | "geoSphere";
  size?: Vector;
}

/** What object.add returns. */
export interface ObjectAddResult {
  id: string;
  meshID: string;
  name: string;
}

/** The fields of object.rename. */
export interface ObjectRenameFields {
  id: string;
  name: string;
}

/** The fields of object.transform. */
export interface ObjectTransformFields {
  id: string;
  translation?: Vector;
  rotation?: Vector | Quaternion;
  degrees?: Vector;
  scale?: Vector;
}

/** The fields of object.parent. */
export interface ObjectParentFields {
  id: string;
  parentID?: string;
  preserveWorld?: boolean;
}

/** The fields of object.visibility. */
export interface ObjectVisibilityFields {
  ids: readonly string[];
  visible: boolean;
}

/** The fields of object.lock. */
export interface ObjectLockFields {
  ids: readonly string[];
  locked: boolean;
}

/** The fields of object.collection. */
export interface ObjectCollectionFields {
  ids: readonly string[];
  collectionID: string;
}

/** The fields of objects.set. */
export interface ObjectsSetFields {
  ids: readonly string[];
  visible?: boolean;
  renderVisible?: boolean;
  locked?: boolean;
  part?: "place" | "light" | "camera";
  settings?: object;
}

/** What objects.set returns. */
export interface ObjectsSetResult {
  ids: string[];
  skipped: string[];
}

/** The fields of objects.material. */
export interface ObjectsMaterialFields {
  ids: readonly string[];
  slot?: number;
  materialID?: string;
  settings?: object;
}

/** What objects.material returns. */
export interface ObjectsMaterialResult {
  ids: string[];
  skipped: string[];
}

/** The fields of objects.modifier. */
export interface ObjectsModifierFields {
  ids: readonly string[];
  kind: string;
  index?: number;
  enabled?: boolean;
  settings?: object;
}

/** What objects.modifier returns. */
export interface ObjectsModifierResult {
  ids: string[];
  skipped: string[];
}

/** The fields of scene.arrange. */
export interface SceneArrangeFields {
  ids?: readonly string[];
  collectionIDs?: readonly string[];
  place: "before" | "after" | "inside";
  toObjectID?: string;
  toCollectionID?: string;
}

/** The fields of object.remove. */
export interface ObjectRemoveFields {
  ids: readonly string[];
}

/** The fields of collections.list. */
export interface CollectionsListFields {
  offset?: number;
  count?: number;
}

/** What collections.list returns. */
export interface CollectionsListResult {
  total: number;
  collections: Json[];
}

/** The fields of collection.add. */
export interface CollectionAddFields {
  collectionID: string;
  name: string;
  parentCollectionID?: string;
}

/** What collection.add returns. */
export interface CollectionAddResult {
  collectionID: string;
  name: string;
}

/** The fields of collection.set. */
export interface CollectionSetFields {
  collectionID: string;
  name?: string;
  parentCollectionID?: string;
  visible?: boolean;
  renderVisible?: boolean;
  locked?: boolean;
}

/** What selection.get returns. */
export interface SelectionGetResult {
  ids: string[];
}

/** The fields of selection.set. */
export interface SelectionSetFields {
  ids: readonly string[];
}

/** What selection.set returns. */
export interface SelectionSetResult {
  count: number;
}

/** The fields of property.get. */
export interface PropertyGetFields {
  id: string;
  property: "translation.x" | "translation.y" | "translation.z" | "scale.x" | "scale.y" | "scale.z";
}

/** What property.get returns. */
export interface PropertyGetResult {
  value: number;
}

/** The fields of property.set. */
export interface PropertySetFields {
  id: string;
  property: "translation.x" | "translation.y" | "translation.z" | "scale.x" | "scale.y" | "scale.z";
  value: number;
}

/** What property.set returns. */
export interface PropertySetResult {
  value: number;
}

/** The fields of mesh.read. */
export interface MeshReadFields {
  id: string;
  include?: readonly string[];
}

/** What mesh.read returns. */
export interface MeshReadResult {
  meshID: string;
  positions: Float64Array;
  counts: Uint32Array;
  indices: Uint32Array;
  uvs?: Float32Array;
  colors?: Float32Array;
  materials?: Uint32Array;
  edges?: Uint32Array;
  edgeFlags?: Uint32Array;
}

/** The fields of mesh.add. */
export interface MeshAddFields {
  id: string;
  meshID: string;
  name: string;
  positions: Float64Array;
  counts: Uint32Array;
  indices: Uint32Array;
  uvs?: Float32Array;
  colors?: Float32Array;
  materials?: Uint32Array;
}

/** What mesh.add returns. */
export interface MeshAddResult {
  id: string;
  meshID: string;
  name: string;
}

/** The fields of mesh.replace. */
export interface MeshReplaceFields {
  id: string;
  positions: Float64Array;
  counts: Uint32Array;
  indices: Uint32Array;
  uvs?: Float32Array;
  colors?: Float32Array;
  materials?: Uint32Array;
}

/** What mesh.replace returns. */
export interface MeshReplaceResult {
  vertexCount: number;
  edgeCount: number;
  faceCount: number;
}

/** The fields of mesh.positions. */
export interface MeshPositionsFields {
  id: string;
  positions: Float64Array;
}

/** The fields of mesh.edit. */
export interface MeshEditFields {
  id: string;
  operation: string;
  part?: string;
  vertices?: readonly number[];
  edges?: readonly number[];
  faces?: readonly number[];
  target?: "all" | "result";
  settings?: object;
}

/** What mesh.edit returns. */
export interface MeshEditResult {
  vertexCount: number;
  edgeCount: number;
  faceCount: number;
  resultCount: number;
}

/** The fields of mesh.reduce. */
export interface MeshReduceFields {
  id: string;
  triangles: number;
  protect?: readonly string[];
  protection?: number;
  symmetric?: boolean;
}

/** What mesh.reduce returns. */
export interface MeshReduceResult {
  vertexCount: number;
  edgeCount: number;
  faceCount: number;
  triangles: number;
  before: number;
  notes: string[];
}

/** The fields of mesh.layers. */
export interface MeshLayersFields {
  id: string;
}

/** What mesh.layers returns. */
export interface MeshLayersResult {
  uv: Json[];
  color: Json[];
}

/** The fields of mesh.addLayer. */
export interface MeshAddLayerFields {
  id: string;
  layer: "uv" | "color";
  name: string;
}

/** What mesh.addLayer returns. */
export interface MeshAddLayerResult {
  layerID: number;
}

/** The fields of mesh.setLayer. */
export interface MeshSetLayerFields {
  id: string;
  layer: "uv" | "color";
  layerID: number;
  name?: string;
  index?: number;
  active?: boolean;
  render?: boolean;
}

/** The fields of mesh.removeLayer. */
export interface MeshRemoveLayerFields {
  id: string;
  layer: "uv" | "color";
  layerID: number;
}

/** The fields of mesh.paintColors. */
export interface MeshPaintColorsFields {
  id: string;
  positions: Float64Array;
  radius: number;
  color?: Vector;
  strength?: number;
  hardness?: number;
  mode?: "paint" | "erase" | "smooth";
  wholeFaces?: boolean;
  mirror?: boolean;
  faces?: readonly number[];
  paletteColor?: string;
}

/** What mesh.paintColors returns. */
export interface MeshPaintColorsResult {
  corners: number;
}

/** The fields of mesh.fillColors. */
export interface MeshFillColorsFields {
  id: string;
  color: Vector;
  faces?: readonly number[];
}

/** The fields of physics.refine. */
export interface PhysicsRefineFields {
  id: string;
}

/** What physics.refine returns. */
export interface PhysicsRefineResult {
  faces: number;
}

/** The fields of light.add. */
export interface LightAddFields {
  id: string;
  name: string;
  kind: "directional" | "point" | "spot" | "area";
  translation?: Vector;
  lookAt?: Vector;
  settings?: object;
}

/** What light.add returns. */
export interface LightAddResult {
  id: string;
  name: string;
}

/** The fields of light.set. */
export interface LightSetFields {
  id: string;
  settings: object;
}

/** The fields of camera.add. */
export interface CameraAddFields {
  id: string;
  name: string;
  translation?: Vector;
  lookAt?: Vector;
  active?: boolean;
  settings?: object;
}

/** What camera.add returns. */
export interface CameraAddResult {
  id: string;
  name: string;
}

/** The fields of camera.set. */
export interface CameraSetFields {
  id: string;
  active?: boolean;
  settings?: object;
}

/** The fields of object.lookAt. */
export interface ObjectLookAtFields {
  id: string;
  lookAt: Vector;
}

/** The fields of volume.add. */
export interface VolumeAddFields {
  id: string;
  name: string;
  kind: "smoke" | "fire" | "fog";
  translation?: Vector;
  settings?: object;
}

/** What volume.add returns. */
export interface VolumeAddResult {
  id: string;
  name: string;
}

/** The fields of volume.set. */
export interface VolumeSetFields {
  id: string;
  kind?: "smoke" | "fire" | "fog";
  keep?: readonly string[];
  settings?: object;
}

/** The fields of volume.emitter. */
export interface VolumeEmitterFields {
  id: string;
  sourceID: string;
  enabled?: boolean;
  settings?: object;
}

/** The fields of volume.obstacle. */
export interface VolumeObstacleFields {
  id: string;
  sourceID: string;
  enabled?: boolean;
}

/** The fields of volume.removeSource. */
export interface VolumeRemoveSourceFields {
  id: string;
  sourceID: string;
}

/** The fields of particles.set. */
export interface ParticlesSetFields {
  id: string;
  starter?: "sparks" | "droplets" | "snow" | "bubbles" | "embers" | "burst";
  settings?: object;
}

/** The fields of particles.remove. */
export interface ParticlesRemoveFields {
  id: string;
}

/** The fields of force.add. */
export interface ForceAddFields {
  id: string;
  name: string;
  kind: "wind" | "vortex" | "attraction" | "turbulence";
  nearID?: string;
  settings?: object;
}

/** What force.add returns. */
export interface ForceAddResult {
  id: string;
}

/** The fields of force.set. */
export interface ForceSetFields {
  id: string;
  kind?: "wind" | "vortex" | "attraction" | "turbulence";
  settings?: object;
}

/** The fields of force.remove. */
export interface ForceRemoveFields {
  id: string;
}

/** The fields of shatter.break. */
export interface ShatterBreakFields {
  id: string;
  settings?: object;
}

/** What shatter.break returns. */
export interface ShatterBreakResult {
  pieces: string[];
  mass: number;
  strength?: number;
  neededStrength?: number;
  warning?: string;
}

/** The fields of shatter.set. */
export interface ShatterSetFields {
  id: string;
  settings: object;
}

/** The fields of shatter.restore. */
export interface ShatterRestoreFields {
  id: string;
}

/** What shatter.restore returns. */
export interface ShatterRestoreResult {
  id: string;
}

/** What rigs.list returns. */
export interface RigsListResult {
  rigs: Json[];
}

/** The fields of object.attachToBone. */
export interface ObjectAttachToBoneFields {
  ids: readonly string[];
  skeletonID: string;
  boneID: string;
  place?: "keep" | "bone" | "hand";
  clipID?: string;
  frame?: number;
}

/** What object.attachToBone returns. */
export interface ObjectAttachToBoneResult {
  notes: string[];
}

/** The fields of object.pickUp. */
export interface ObjectPickUpFields {
  ids: readonly string[];
  skeletonID: string;
  boneID: string;
  place?: "keep" | "bone" | "hand";
  clipID?: string;
  frame?: number;
}

/** What object.pickUp returns. */
export interface ObjectPickUpResult {
  notes: string[];
}

/** The fields of object.letGo. */
export interface ObjectLetGoFields {
  ids: readonly string[];
  clipID?: string;
  frame?: number;
}

/** What object.letGo returns. */
export interface ObjectLetGoResult {
  notes: string[];
}

/** The fields of object.detachFromBone. */
export interface ObjectDetachFromBoneFields {
  ids: readonly string[];
  clipID?: string;
  frame?: number;
}

/** What object.detachFromBone returns. */
export interface ObjectDetachFromBoneResult {
  notes: string[];
}

/** The fields of rig.get. */
export interface RigGetFields {
  skeletonID: string;
}

/** What rig.get returns. */
export interface RigGetResult {
  name: string;
  bones: Json[];
  groups: Json[];
  poses: Json[];
  ik: Json[];
  shapes: Json[];
}

/** The fields of rig.remove. */
export interface RigRemoveFields {
  skeletonID: string;
}

/** The fields of rig.lockBone. */
export interface RigLockBoneFields {
  skeletonID: string;
  boneID: string;
  locked: boolean;
}

/** The fields of rig.getWeights. */
export interface RigGetWeightsFields {
  id: string;
}

/** What rig.getWeights returns. */
export interface RigGetWeightsResult {
  skeletonID: string;
  bones: string[];
  joints: Uint32Array;
  weights: Float32Array;
  moreJoints?: Uint32Array;
  moreWeights?: Float32Array;
}

/** The fields of rig.setWeights. */
export interface RigSetWeightsFields {
  id: string;
  skeletonID: string;
  bones: readonly string[];
  joints: Uint32Array;
  weights: Float32Array;
  moreJoints?: Uint32Array;
  moreWeights?: Float32Array;
  indices?: Uint32Array;
}

/** What rig.setWeights returns. */
export interface RigSetWeightsResult {
  changed: number;
}

/** The fields of rig.reduceBones. */
export interface RigReduceBonesFields {
  skeletonID: string;
  bones: readonly string[];
  count?: number;
}

/** What rig.reduceBones returns. */
export interface RigReduceBonesResult {
  before: number;
  after: number;
  points: number;
  removed: Json[];
  shift?: Json;
  notes: string[];
  summary: string;
}

/** The fields of rig.parentBone. */
export interface RigParentBoneFields {
  skeletonID: string;
  boneID: string;
  parentBoneID?: string;
}

/** The fields of rig.mirrorBone. */
export interface RigMirrorBoneFields {
  skeletonID: string;
  boneID: string;
}

/** What rig.mirrorBone returns. */
export interface RigMirrorBoneResult {
  bones: Json[];
}

/** The fields of rig.group. */
export interface RigGroupFields {
  skeletonID: string;
  operation?: "add" | "update" | "remove" | "ready" | "colors" | "showAll";
  groupID?: string;
  name?: string;
  bones?: readonly string[];
  groupColor?: "blue" | "teal" | "violet" | "yellow" | "red" | "gray" | "none";
  visible?: boolean;
}

/** What rig.group returns. */
export interface RigGroupResult {
  groups: Json[];
}

/** The fields of rig.removePose. */
export interface RigRemovePoseFields {
  skeletonID: string;
  poseID: string;
}

/** The fields of rig.matchIK. */
export interface RigMatchIkFields {
  skeletonID: string;
  ikID: string;
  value?: number;
}

/** The fields of rig.removeIK. */
export interface RigRemoveIkFields {
  skeletonID: string;
  ikID: string;
}

/** The fields of rig.driveShape. */
export interface RigDriveShapeFields {
  skeletonID: string;
  id: string;
  shapeKeyID: string;
  boneID?: string;
  rotation?: Quaternion;
  falloffDegrees?: number;
  value?: number;
  enabled?: boolean;
}

/** The fields of character.add. */
export interface CharacterAddFields {
  id: string;
  skeletonID: string;
  name: string;
  build?: "hero" | "tall" | "small" | "stocky" | "realistic";
  height?: number;
  head?: number;
  legs?: number;
  width?: number;
  detail?: "lowPoly" | "medium" | "high" | "highest";
  faceStyle?: "natural" | "anime";
  skin?: Color;
  hair?: Color;
  top?: Color;
  bottom?: Color;
  shoes?: Color;
  eyes?: Color;
  lips?: Color;
  belt?: Color;
  eyeWhites?: Color;
  pupils?: Color;
  brows?: Color;
  mouth?: Color;
  nails?: Color;
  hands?: "full" | "simple";
  handSize?: number;
  fingerLength?: number;
  fingerThickness?: number;
  knuckles?: number;
  nailLength?: number;
  expressions?: boolean;
  blinks?: boolean;
  translation?: Vector;
  turnDegrees?: number;
  moves?: readonly string[];
  style?: "natural" | "bouncy" | "heavy";
  speed?: number;
  fps?: number;
}

/** What character.add returns. */
export interface CharacterAddResult {
  id: string;
  name: string;
  skeletonID: string;
  clips: Json[];
  expressions: string[];
  grip?: Json;
  gunGrip?: Json[];
}

/** The fields of character.hair. */
export interface CharacterHairFields {
  id: string;
  skeletonID: string;
  style?: "short" | "swept" | "spiky" | "curly" | "bob" | "long" | "ponytail" | "bun" | "braid" | "twin_braids" | "flowing" | "layered" | "high_ponytail" | "ribbon_braids";
  finish?: "locks" | "cards" | "strands";
  length?: number;
  volume?: number;
  parting?: number;
  curl?: number;
  mess?: number;
  density?: number;
  seed?: number;
  color?: Color;
  layers?: Json[];
  picture?: object;
  swing?: number;
  stiffness?: number;
  overEyes?: number;
  shineHeight?: number;
  shineStrength?: number;
  darkness?: number;
  ribbonColor?: Color;
}

/** What character.hair returns. */
export interface CharacterHairResult {
  id: string;
  triangles: number;
  layers?: Json[];
  swing?: number;
  stiffness?: number;
  overEyes?: number;
  shineHeight?: number;
  shineStrength?: number;
  darkness?: number;
}

/** The fields of character.face. */
export interface CharacterFaceFields {
  id: string;
  preset?: "classic" | "fighter" | "gentle" | "resolute" | "defiant" | "atelier";
  settings?: object;
  look?: "calm" | "smirk" | "fierce";
  amount?: number;
  reset?: boolean;
}

/** What character.face returns. */
export interface CharacterFaceResult {
  id: string;
  look: string;
  settings: Json;
}

/** The fields of character.blink. */
export interface CharacterBlinkFields {
  id: string;
  enabled?: boolean;
}

/** What character.blink returns. */
export interface CharacterBlinkResult {
  id: string;
  enabled: boolean;
}

/** The fields of character.ruffle. */
export interface CharacterRuffleFields {
  id: string;
  skeletonID: string;
  place?: "waist" | "neck" | "sleeves" | "wrists";
  settings?: object;
}

/** What character.ruffle returns. */
export interface CharacterRuffleResult {
  id: string;
  triangles: number;
}

/** The fields of character.hands. */
export interface CharacterHandsFields {
  skeletonID: string;
  side?: "left" | "right" | "both";
  pose?: "rest" | "relaxed" | "open" | "fist" | "point" | "hip" | "hold" | "pinch";
  toward?: "rest" | "relaxed" | "open" | "fist" | "point" | "hip" | "hold" | "pinch";
  amount?: number;
  curl?: number;
  spread?: number;
  thumb?: number;
  gripID?: string;
  grasp?: "auto" | "around" | "pinch" | "between";
  wrist?: boolean;
  clipID?: string;
  frame?: number;
}

/** What character.hands returns. */
export interface CharacterHandsResult {
  touching: Json[];
  clips: string[];
  notes: string[];
}

/** The fields of character.dress. */
export interface CharacterDressFields {
  skeletonID: string;
  outfit?: "everyday" | "explorer" | "rider" | "winter";
  pieces?: readonly string[];
  takeOff?: readonly string[];
  looseness?: number;
  length?: number;
  sleeves?: number;
  bootShape?: "soft" | "heeled";
  shirtShape?: "plain" | "blouse";
  color?: Color;
  trim?: Color;
  triangles?: number;
  replace?: boolean;
}

/** What character.dress returns. */
export interface CharacterDressResult {
  pieces: Json[];
  triangles: number;
}

/** The fields of character.strap. */
export interface CharacterStrapFields {
  skeletonID: string;
  id?: string;
  strapSet?: "corset" | "shoulders" | "belt" | "thigh" | "cuffs" | "bracers" | "boots";
  strap?: object;
  remove?: boolean;
}

/** What character.strap returns. */
export interface CharacterStrapResult {
  straps: Json[];
  triangles: number;
}

/** The fields of character.moves. */
export interface CharacterMovesFields {
  skeletonID: string;
  name?: string;
  moves?: readonly string[];
  style?: "natural" | "bouncy" | "heavy";
  speed?: number;
  fps?: number;
  replace?: boolean;
}

/** What character.moves returns. */
export interface CharacterMovesResult {
  clips: Json[];
  grip?: Json;
  gunGrip?: Json[];
}

/** The fields of character.gun. */
export interface CharacterGunFields {
  skeletonID: string;
  ids: readonly string[];
  gun: "rifle" | "pistol";
  moves?: readonly string[];
  style?: "natural" | "bouncy" | "heavy";
  speed?: number;
  fps?: number;
  replace?: boolean;
}

/** What character.gun returns. */
export interface CharacterGunResult {
  gunID: string;
  boltID: string;
  magazineID: string;
  isNew: boolean;
  hidden: string[];
  clips: Json[];
}

/** The fields of animal.add. */
export interface AnimalAddFields {
  id: string;
  skeletonID: string;
  name: string;
  animal?: "dog" | "horse" | "deer";
  height?: number;
  length?: number;
  legs?: number;
  neck?: number;
  neckAngle?: number;
  head?: number;
  headAngle?: number;
  snout?: number;
  ears?: number;
  tail?: number;
  tailWidth?: number;
  tailAngle?: number;
  width?: number;
  cannon?: number;
  hooves?: boolean;
  mane?: boolean;
  antlers?: boolean;
  coat?: Color;
  belly?: Color;
  hair?: Color;
  feet?: Color;
  nose?: Color;
  eyes?: Color;
  earFur?: Color;
  horn?: Color;
  translation?: Vector;
  turnDegrees?: number;
  moves?: readonly string[];
  speed?: number;
  fps?: number;
}

/** What animal.add returns. */
export interface AnimalAddResult {
  id: string;
  name: string;
  skeletonID: string;
  clips: Json[];
}

/** The fields of animal.shape. */
export interface AnimalShapeFields {
  id: string;
  animal?: "dog" | "horse" | "deer";
  height?: number;
  length?: number;
  legs?: number;
  neck?: number;
  neckAngle?: number;
  head?: number;
  headAngle?: number;
  snout?: number;
  ears?: number;
  tail?: number;
  tailWidth?: number;
  tailAngle?: number;
  width?: number;
  cannon?: number;
  hooves?: boolean;
  mane?: boolean;
  antlers?: boolean;
  coat?: Color;
  belly?: Color;
  hair?: Color;
  feet?: Color;
  nose?: Color;
  eyes?: Color;
  earFur?: Color;
  horn?: Color;
}

/** What animal.shape returns. */
export interface AnimalShapeResult {
  id: string;
}

/** The fields of animal.moves. */
export interface AnimalMovesFields {
  skeletonID: string;
  name?: string;
  moves?: readonly string[];
  speed?: number;
  fps?: number;
  replace?: boolean;
}

/** What animal.moves returns. */
export interface AnimalMovesResult {
  clips: Json[];
}

/** The fields of motion.check. */
export interface MotionCheckFields {
  skeletonID: string;
  clipID?: string;
  speed?: number;
}

/** What motion.check returns. */
export interface MotionCheckResult {
  clips: Json[];
}

/** The fields of motion.transfer. */
export interface MotionTransferFields {
  skeletonID: string;
  sourceSkeletonID: string;
  clipID: string;
  name?: string;
  tempo?: "natural" | "recorded";
  travel?: "keep" | "onTheSpot" | "overGround";
  facesForward?: boolean;
  plantFeet?: boolean;
  loops?: boolean;
  startFrame?: number;
  endFrame?: number;
  fps?: number;
  bones?: readonly string[];
  sourceBones?: readonly string[];
  stillBones?: readonly string[];
  replace?: boolean;
}

/** What motion.transfer returns. */
export interface MotionTransferResult {
  clipID: string;
  name: string;
  frames: number;
  fps: number;
  loops: boolean;
  speed: number;
  feetPlanted: boolean;
  matches: Json[];
  findings: string[];
  notes: string[];
}

/** The fields of key.move. */
export interface KeyMoveFields {
  frames?: number;
  value?: number;
  axes?: readonly number[];
  clipID?: string;
  ownerID?: string;
  curves?: readonly string[];
  keys?: readonly string[];
  fromFrame?: number;
  toFrame?: number;
}

/** The fields of key.scale. */
export interface KeyScaleFields {
  pivotFrame: number;
  factor: number;
  clipID?: string;
  ownerID?: string;
  curves?: readonly string[];
  keys?: readonly string[];
  fromFrame?: number;
  toFrame?: number;
}

/** The fields of key.handle. */
export interface KeyHandleFields {
  side: "incoming" | "outgoing";
  slope: number;
  axis?: number;
  weight?: number;
  aligned?: boolean;
  clipID?: string;
  ownerID?: string;
  curves?: readonly string[];
  keys?: readonly string[];
  fromFrame?: number;
  toFrame?: number;
}

/** The fields of key.remove. */
export interface KeyRemoveFields {
  clipID?: string;
  ownerID?: string;
  curves?: readonly string[];
  keys?: readonly string[];
  fromFrame?: number;
  toFrame?: number;
}

/** The fields of curve.edit. */
export interface CurveEditFields {
  operation: "insert" | "interpolation" | "ease" | "copy" | "cut" | "duplicate" | "extrapolation" | "addModifier" | "clearModifiers";
  clipID?: string;
  ownerID?: string;
  curves?: readonly string[];
  keys?: readonly string[];
  fromFrame?: number;
  toFrame?: number;
  frame?: number;
  value?: number;
  vector?: Vector;
  channel?: "position" | "rotation" | "scale" | "constraintInfluence" | "locationX" | "locationY" | "locationZ" | "scaleX" | "scaleY" | "scaleZ" | "lightIntensity" | "lightRed" | "lightGreen" | "lightBlue" | "cameraFocalLength" | "cameraSensorWidth" | "cameraSensorHeight" | "cameraShiftX" | "cameraShiftY" | "cameraFocusDistance" | "cameraFStop" | "baseRed" | "baseGreen" | "baseBlue" | "opacity" | "roughness" | "metallic" | "emissionRed" | "emissionGreen" | "emissionBlue" | "jointX" | "jointY" | "jointZ" | "jointAngle" | "shapeWeight" | "faceControlX" | "faceControlY" | "bevelWidth" | "thickness" | "deformFactor" | "modifierNumber" | "geometryInput" | "shaderInput" | "custom";
  boneID?: string;
  elementID?: string;
  key?: string;
  interpolation?: "step" | "linear" | "cubicHermite";
  ease?: "none" | "sine" | "cubic" | "back" | "bounce" | "elastic";
  direction?: "easeIn" | "easeOut" | "easeInOut";
  frames?: number;
  toTimeFrame?: number;
  toClipID?: string;
  toObjectID?: string;
  extrapolation?: "constant" | "cycle" | "pingPong" | "continueSlope" | "cycleOffset";
  kind?: "affine" | "limit" | "wave" | "noise" | "stepped";
  settings?: object;
}

/** What curve.edit returns. */
export interface CurveEditResult {
  skipped: string[];
}

/** The fields of marker.edit. */
export interface MarkerEditFields {
  operation: "add" | "update" | "remove";
  markerID: string;
  clipID?: string;
  name?: string;
  frame?: number;
  cameraID?: string;
  clearCamera?: boolean;
}

/** The fields of clip.set. */
export interface ClipSetFields {
  clipID?: string;
  name?: string;
  startFrame?: number;
  endFrame?: number;
}

/** What composite.get returns. */
export interface CompositeGetResult {
  usedInRenders: boolean;
  nodes: Json[];
  links: Json[];
  outputID?: string;
  colors: "scene" | "file";
}

/** The fields of composite.look. */
export interface CompositeLookFields {
  look: "studio" | "softGlow" | "cinema" | "crisp" | "noir" | "dreamy" | "depthHaze" | "shallowFocus" | "objectInColor";
  objectIDs?: readonly string[];
  distance?: number;
}

/** The fields of composite.add. */
export interface CompositeAddFields {
  nodeID: string;
  operation: "input" | "solid" | "colorBalance" | "liftGammaGain" | "offsetPowerSlope" | "hueSaturation" | "brightnessContrast" | "exposure" | "curves" | "colorRamp" | "vignette" | "filmGrain" | "glare" | "defocus" | "sharpen" | "filter" | "gaussianBlur" | "blur" | "lens" | "motionBlur" | "denoise" | "objectMask" | "materialMask" | "depthMask" | "ellipse" | "evenMask" | "combineMasks" | "refineMask" | "invertMask" | "opacityMask" | "greenScreen" | "brightnessKey" | "blend" | "over" | "mix" | "cutOut" | "depthCombine" | "separateChannel" | "combineChannels" | "transform";
  name?: string;
  settings?: object;
  objectIDs?: readonly string[];
  materialIDs?: readonly string[];
  afterID?: string;
  fromID?: string;
  x?: number;
  y?: number;
}

/** What composite.add returns. */
export interface CompositeAddResult {
  nodeID: string;
}

/** The fields of composite.set. */
export interface CompositeSetFields {
  nodeID: string;
  name?: string;
  settings?: object;
  objectIDs?: readonly string[];
  materialIDs?: readonly string[];
  x?: number;
  y?: number;
}

/** The fields of composite.source. */
export interface CompositeSourceFields {
  nodeID: string;
  name?: string;
  sceneID?: string;
  viewLayerID?: string;
  cameraID?: string;
  imageID?: string;
}

/** The fields of composite.edit. */
export interface CompositeEditFields {
  operation: "connect" | "disconnect" | "output" | "remove" | "duplicate" | "mute" | "unmute" | "tidy" | "useInRenders" | "skipInRenders" | "colorsLikeScene" | "colorsAsInFile" | "clear";
  nodeID?: string;
  fromID?: string;
  input?: string;
  newNodeID?: string;
}

/** The fields of materials.list. */
export interface MaterialsListFields {
  offset?: number;
  count?: number;
}

/** What materials.list returns. */
export interface MaterialsListResult {
  total: number;
  materials: Json[];
}

/** The fields of images.list. */
export interface ImagesListFields {
  offset?: number;
  count?: number;
}

/** What images.list returns. */
export interface ImagesListResult {
  total: number;
  images: Json[];
}

/** The fields of material.slots. */
export interface MaterialSlotsFields {
  id: string;
}

/** What material.slots returns. */
export interface MaterialSlotsResult {
  slots: string[];
}

/** The fields of material.add. */
export interface MaterialAddFields {
  materialID: string;
  name: string;
  settings?: object;
}

/** What material.add returns. */
export interface MaterialAddResult {
  materialID: string;
  name: string;
}

/** The fields of material.set. */
export interface MaterialSetFields {
  materialID: string;
  name?: string;
  settings?: object;
}

/** The fields of material.copy. */
export interface MaterialCopyFields {
  materialID: string;
  newMaterialID: string;
  name?: string;
}

/** What material.copy returns. */
export interface MaterialCopyResult {
  materialID: string;
  name: string;
}

/** The fields of material.remove. */
export interface MaterialRemoveFields {
  materialID: string;
}

/** What materials.removeUnused returns. */
export interface MaterialsRemoveUnusedResult {
  materialIDs: string[];
}

/** The fields of material.assign. */
export interface MaterialAssignFields {
  id: string;
  slot?: number;
  materialID: string;
}

/** The fields of material.unassign. */
export interface MaterialUnassignFields {
  id: string;
  slot?: number;
}

/** The fields of material.texture. */
export interface MaterialTextureFields {
  materialID: string;
  channel: "baseColor" | "normal" | "occlusion" | "metallicRoughness" | "emissive";
  imageID: string;
  settings?: object;
}

/** The fields of material.clearTexture. */
export interface MaterialClearTextureFields {
  materialID: string;
  channel: "baseColor" | "normal" | "occlusion" | "metallicRoughness" | "emissive";
}

/** What palette.get returns. */
export interface PaletteGetResult {
  hasPalette: boolean;
  look?: string;
  looks: string[];
  colors: Json[];
  paintedObjects?: string[];
}

/** The fields of palette.edit. */
export interface PaletteEditFields {
  collect?: boolean;
  swatches?: Json[];
  looks?: Json[];
  look?: string;
  links?: Json[];
  fills?: Json[];
  remove?: boolean;
}

/** What palette.edit returns. */
export interface PaletteEditResult {
  notes: string[];
}

/** The fields of textures.combine. */
export interface TexturesCombineFields {
  ids: readonly string[];
  name?: string;
  settings?: object;
}

/** What textures.combine returns. */
export interface TexturesCombineResult {
  materialID: string;
  images: Json;
  notes: string[];
  sets: Json[];
}

/** The fields of textures.bake. */
export interface TexturesBakeFields {
  pairs: Json[];
  maps?: readonly string[];
  name?: string;
  settings?: object;
}

/** What textures.bake returns. */
export interface TexturesBakeResult {
  materialID: string;
  images: Json;
  notes: string[];
  sets: Json[];
}

/** The fields of textures.bakeLight. */
export interface TexturesBakeLightFields {
  ids: readonly string[];
  name?: string;
  settings?: object;
}

/** What textures.bakeLight returns. */
export interface TexturesBakeLightResult {
  imageID: string;
  materialIDs: string[];
  width: number;
  height: number;
  notes: string[];
}

/** The fields of textures.bakePointLight. */
export interface TexturesBakePointLightFields {
  ids: readonly string[];
  settings?: object;
}

/** What textures.bakePointLight returns. */
export interface TexturesBakePointLightResult {
  ids: string[];
  points: number;
  notes: string[];
}

/** The fields of textures.removeLight. */
export interface TexturesRemoveLightFields {
  ids: readonly string[];
}

/** The fields of modifiers.list. */
export interface ModifiersListFields {
  id: string;
}

/** What modifiers.list returns. */
export interface ModifiersListResult {
  modifiers: Json[];
}

/** The fields of modifier.add. */
export interface ModifierAddFields {
  id: string;
  modifierID: string;
  kind: string;
  name?: string;
  enabled?: boolean;
  index?: number;
  settings?: object;
}

/** What modifier.add returns. */
export interface ModifierAddResult {
  modifierID: string;
}

/** The fields of modifier.set. */
export interface ModifierSetFields {
  id: string;
  modifierID: string;
  name?: string;
  enabled?: boolean;
  settings?: object;
}

/** The fields of modifier.move. */
export interface ModifierMoveFields {
  id: string;
  modifierID: string;
  index: number;
}

/** The fields of modifier.remove. */
export interface ModifierRemoveFields {
  id: string;
  modifierID: string;
}

/** The fields of modifier.apply. */
export interface ModifierApplyFields {
  id: string;
  modifierID: string;
}

/** What modifier.apply returns. */
export interface ModifierApplyResult {
  vertexCount: number;
  edgeCount: number;
  faceCount: number;
}

/** The fields of graph.get. */
export interface GraphGetFields {
  id: string;
}

/** What graph.get returns. */
export interface GraphGetResult {
  nodes: Json[];
}

/** The fields of graph.mute. */
export interface GraphMuteFields {
  id: string;
  nodeID: string;
  muted: boolean;
}

/** The fields of graph.clear. */
export interface GraphClearFields {
  id: string;
}

/** Settings that are left out keep their values. */
export interface MaterialSettings {
  baseColor?: Color;
  metallic?: number;
  roughness?: number;
  normalScale?: number;
  occlusionStrength?: number;
  emissive?: Vector;
  doubleSided?: boolean;
  clearcoat?: number;
  clearcoatRoughness?: number;
  sheenColor?: Vector;
  sheenRoughness?: number;
  transmission?: number;
  ior?: number;
  tintDepth?: number;
  softEdges?: number;
  dispersion?: number;
  iridescence?: number;
  iridescenceThicknessNM?: number;
  surfacePattern?: "none" | "marble" | "woodGrain" | "checker" | "brushedMetal" | "terrazzo" | "brick" | "carbonWeave" | "waterRipples" | "hammeredMetal" | "hexMosaic" | "stainedGlass" | "damascusSteel" | "circuitTrace" | "scales" | "herringbone" | "goldFiligree" | "crackedIce" | "knittedFabric" | "cobblestone" | "moroccanZellige" | "obsidianLava" | "aztecCarving" | "bioluminescentCircuit" | "artDecoChevron" | "holographicPrism" | "crackedEarth" | "wovenRattan" | "emeraldMoss" | "celticKnot" | "motherOfPearl" | "porcelainKintsugi" | "bioluminescentRunes" | "terracottaRoofTile" | "bioluminescentCoral" | "venetianPlaster" | "starryOpal" | "quiltedLeather" | "stainedOakPlanks" | "cloisonneEnamel" | "celestialStarfield" | "patinaCopper" | "japaneseSeigaiha" | "sandstoneCarving" | "crystalWaterCaustics" | "neonRainStreaks" | "brushedTitaniumHex" | "muranoSwirlGlass" | "renaissanceFresco" | "gildedArtNouveau" | "auroraPlasmaCore" | "incaPolygonalStone" | "wovenAndeanTextile" | "egyptianHieroglyphs" | "desertSandRipples" | "cherryBlossomPetals" | "shojiPaperLattice" | "frostedSnowSparkle" | "stainedTudorTimber" | "damaskRoyalSilk" | "galaxyNebulaCrystal" | "basaltHexColumns" | "solarGoldLeaf" | "bioluminescentMycelium" | "persianCarpetWeave" | "glacierBlueIce" | "tibetanMandalaGold" | "bioluminescentJellyfish" | "wroughtIronScrollwork";
  patternScale?: number;
  subsurface?: number;
  subsurfaceColor?: Vector;
  skinRadiusMM?: Vector;
  skinMask?: boolean;
  skinDetail?: number;
  alphaMode?: "opaque" | "mask" | "blend";
  alphaCutoff?: number;
}

/** Settings that are left out keep their values. */
export interface TextureSettings {
  wrap?: "repeat" | "clampToEdge" | "mirroredRepeat";
  filter?: "nearest" | "linear";
}

/** Settings that are left out keep their values. */
export interface LightSettings {
  color?: Vector;
  intensity?: number;
  range?: number;
  castsShadows?: boolean;
  innerCone?: number;
  outerCone?: number;
  width?: number;
  height?: number;
}

/** Settings that are left out keep their values. */
export interface CameraSettings {
  focalLength?: number;
  orthographicWidth?: number;
  sensorWidth?: number;
  sensorHeight?: number;
  shiftRight?: number;
  shiftUp?: number;
  squeeze?: number;
  blur?: boolean;
  fStop?: number;
}

/** For mesh.bevel. */
export interface BevelSettings {
  width: number;
  segments?: number;
  profile?: number;
  corner?: "smooth" | "flat" | "point";
}

/** For mesh.bridge. */
export interface BridgeSettings {
  twist?: number;
  cuts?: number;
}

/** For mesh.cut. */
export interface CutSettings {
  points: readonly number[];
  closed?: boolean;
  through?: boolean;
  direction?: Vector;
}

/** For mesh.extrude. */
export interface ExtrudeSettings {
  distance: number;
  individual?: boolean;
}

/** For mesh.gridFill. */
export interface GridFillSettings {
  span?: number;
  offset?: number;
  simple?: boolean;
}

/** For mesh.inset. */
export interface InsetSettings {
  thickness: number;
  depth?: number;
  individual?: boolean;
}

/** For mesh.loopCut. */
export interface LoopCutSettings {
  count?: number;
  slide?: number;
}

/** For mesh.poke. */
export interface PokeSettings {
  offset?: number;
}

/** For mesh.rotate. */
export interface RotateSettings {
  degrees: number;
  axis?: Vector;
  pivot?: Vector;
}

/** For mesh.scale. */
export interface ScaleSettings {
  factors: Vector;
  pivot?: Vector;
}

/** For mesh.shrinkFatten. */
export interface ShrinkFattenSettings {
  distance: number;
}

/** For mesh.smooth. */
export interface SmoothSettings {
  factor?: number;
  iterations?: number;
}

/** For mesh.sphere. */
export interface SphereSettings {
  factor?: number;
}

/** For mesh.spin. */
export interface SpinSettings {
  axis?: "x" | "y" | "z";
  degrees?: number;
  steps?: number;
}

/** For mesh.subdivide. */
export interface SubdivideSettings {
  cuts?: number;
}

/** For mesh.translate. */
export interface TranslateSettings {
  offset: Vector;
  pivot?: Vector;
}

/** For mesh.uvProject. */
export interface UVProjectSettings {
  method?: "planar" | "box" | "cylindrical";
  scale?: number;
  axis?: "x" | "y" | "z";
}

/** For mesh.uvUnwrap. */
export interface UVUnwrapSettings {
  angleDegrees?: number;
  textureSize?: number;
  paddingPixels?: number;
}

/** For mesh.weld. */
export interface WeldSettings {
  distance?: number;
}

/** For mesh.bevelVertices. */
export interface BevelVerticesSettings {
  width?: number;
  segments?: number;
  profile?: number;
  corner?: "smooth" | "flat";
}

/** For mesh.rip. */
export interface RipSettings {
  distance?: number;
  direction?: number;
  fill?: boolean;
}

/** For mesh.deleteLoop. */
export interface DeleteLoopSettings {
  whole?: boolean;
}

/** For mesh.dissolveFlat. */
export interface DissolveFlatSettings {
  angle?: number;
  keepBorders?: boolean;
}

/** For mesh.trianglesToQuads. */
export interface TrianglesToQuadsSettings {
  faceAngle?: number;
  shapeAngle?: number;
  compareUVs?: boolean;
  compareColors?: boolean;
  compareSeams?: boolean;
  compareSharp?: boolean;
  compareMaterials?: boolean;
}

/** For mesh.reduceSubdivision. */
export interface ReduceSubdivisionSettings {
  levels?: number;
}

/** For mesh.pushPull. */
export interface PushPullSettings {
  distance?: number;
}

/** For mesh.shear. */
export interface ShearSettings {
  angle?: number;
  axis?: "x" | "y" | "z";
  across?: "x" | "y" | "z";
}

/** For mesh.offsetEdgeLoops. */
export interface OffsetEdgeLoopsSettings {
  width?: number;
}

/** For mesh.solidifyFaces. */
export interface SolidifyFacesSettings {
  thickness?: number;
}

/** For mesh.wireframeFaces. */
export interface WireframeFacesSettings {
  width?: number;
  thickness?: number;
}

/** For mesh.intersect. */
export interface IntersectSettings {
  keep?: "cut" | "combine" | "subtract" | "keep overlap";
  within?: boolean;
  separate?: boolean;
}

/** For object.addArray. Settings that are left out use the values MacPoly starts with. */
export interface ArrayModifier {
  count?: number;
  offset?: Vector;
  rotationDegrees?: Vector;
  scale?: Vector;
}

/** For object.addBevel. Settings that are left out use the values MacPoly starts with. */
export interface BevelModifier {
  width?: number;
  segments?: number;
  filter?: "all" | "angle" | "sharp" | "weight";
  angleDegrees?: number;
  points?: boolean;
  profile?: number;
  corner?: "smooth" | "flat" | "point";
  earlierCorners?: boolean;
}

/** For object.addBody. Settings that are left out use the values MacPoly starts with. */
export interface BodyModifier {
  radius?: number;
  detail?: number;
  smoothing?: number;
}

/** For object.addBoolean. Settings that are left out use the values MacPoly starts with. */
export interface BooleanModifier {
  targetObject: string;
  booleanOp?: "union" | "difference" | "intersection";
}

/** For object.addBuild. Settings that are left out use the values MacPoly starts with. */
export interface BuildModifier {
  progress?: number;
  seconds?: number;
  start?: number;
  order?: "rise" | "scatter" | "asMade";
  axis?: "x" | "y" | "z";
  reversed?: boolean;
  wholeParts?: boolean;
  seed?: number;
}

/** For object.addCurve. Settings that are left out use the values MacPoly starts with. */
export interface CurveModifier {
  targetObject: string;
  axis?: "x" | "y" | "z";
  curveOffset?: number;
  rollDegrees?: number;
  stretch?: boolean;
}

/** For object.addCurveArray. Settings that are left out use the values MacPoly starts with. */
export interface CurveArrayModifier {
  targetObject: string;
  axis?: "x" | "y" | "z";
  spacing?: "count" | "distance" | "fit";
  count?: number;
  distance?: number;
  gap?: number;
  curveOffset?: number;
  rollDegrees?: number;
}

/** For object.addDecimate. Settings that are left out use the values MacPoly starts with. */
export interface DecimateModifier {
  ratio?: number;
  preserveBoundaries?: boolean;
}

/** For object.addDisplace. Settings that are left out use the values MacPoly starts with. */
export interface DisplaceModifier {
  strength?: number;
  noiseScale?: number;
  octaves?: number;
  seed?: number;
}

/** For object.addFollow. Settings that are left out use the values MacPoly starts with. */
export interface FollowModifier {
  targetObject?: string;
  manner?: "surface" | "cage" | "object";
  smoothing?: number;
  strength?: number;
  reach?: number;
  fit?: string;
}

/** For object.addHide. Settings that are left out use the values MacPoly starts with. */
export interface HideModifier {
}

/** For object.addMirror. Settings that are left out use the values MacPoly starts with. */
export interface MirrorModifier {
  axis?: "x" | "y" | "z";
  weldCenter?: boolean;
  weldTolerance?: number;
  bisect?: boolean;
}

/** For object.addProject. Settings that are left out use the values MacPoly starts with. */
export interface ProjectModifier {
  source?: string;
  width?: number;
  aspect?: number;
  roll?: number;
  uvLayer?: number;
}

/** For object.addRelief. Settings that are left out use the values MacPoly starts with. */
export interface ReliefModifier {
  image?: string;
  height?: number;
  level?: number;
  repeats?: number;
  direction?: "outward" | "x" | "y" | "z";
  uvLayer?: number;
}

/** For object.addRemesh. Settings that are left out use the values MacPoly starts with. */
export interface RemeshModifier {
  voxelSize?: number;
  maxResolution?: number;
}

/** For object.addScrew. Settings that are left out use the values MacPoly starts with. */
export interface ScrewModifier {
  angleDegrees?: number;
  steps?: number;
  screwOffset?: number;
  axis?: "x" | "y" | "z";
}

/** For object.addShrinkwrap. Settings that are left out use the values MacPoly starts with. */
export interface ShrinkwrapModifier {
  targetObject: string;
  axis?: "x" | "y" | "z" | "none";
  negativeDirection?: boolean;
  bidirectional?: boolean;
  surfaceOffset?: number;
  maxDistance?: number;
  strength?: number;
}

/** For object.addSimpleDeform. Settings that are left out use the values MacPoly starts with. */
export interface SimpleDeformModifier {
  deformMode?: "twist" | "bend" | "taper";
  axis?: "x" | "y" | "z";
  angleDegrees?: number;
  factor?: number;
}

/** For object.addSmooth. Settings that are left out use the values MacPoly starts with. */
export interface SmoothModifier {
  factor?: number;
  iterations?: number;
}

/** For object.addSolidify. Settings that are left out use the values MacPoly starts with. */
export interface SolidifyModifier {
  thickness?: number;
  offset?: number;
  createRim?: boolean;
}

/** For object.addSpan. Settings that are left out use the values MacPoly starts with. */
export interface SpanModifier {
  from?: string;
  to?: string;
  axis?: "x" | "y" | "z";
  leaving?: "-Z" | "+Z" | "+X" | "-X" | "+Y" | "-Y";
  arriving?: "-Z" | "+Z" | "+X" | "-X" | "+Y" | "-Y";
  stretch?: boolean;
  bend?: number;
  sag?: number;
  roll?: number;
}

/** For object.addSubdivide. Settings that are left out use the values MacPoly starts with. */
export interface SubdivideModifier {
  levels?: number;
  viewportLevels?: number;
  preserveBoundaries?: boolean;
  pinBoundaryCorners?: boolean;
}

/** For object.addTransfer. Settings that are left out use the values MacPoly starts with. */
export interface TransferModifier {
  targetObject: string;
  transferChannel?: "uv" | "mask" | "normal" | "materialSlot";
  maxDistance?: number;
}

/** For object.addTriangulate. Settings that are left out use the values MacPoly starts with. */
export interface TriangulateModifier {
}

/** For object.addWaves. Settings that are left out use the values MacPoly starts with. */
export interface WavesModifier {
  shape?: "rows" | "rings";
  up?: "x" | "y" | "z";
  center?: string;
  height?: number;
  length?: number;
  speed?: number;
  shift?: number;
  angle?: number;
  fade?: number;
}

/** For object.addWeightedNormal. Settings that are left out use the values MacPoly starts with. */
export interface WeightedNormalModifier {
  normalMode?: "faceArea" | "cornerAngle" | "faceAreaAndAngle";
  normalWeight?: number;
  normalThreshold?: number;
  keepSharp?: boolean;
}

/** For object.addWeld. Settings that are left out use the values MacPoly starts with. */
export interface WeldModifier {
  weldTolerance?: number;
  connectedOnly?: boolean;
}

/** For object.addWireframe. Settings that are left out use the values MacPoly starts with. */
export interface WireframeModifier {
  thickness?: number;
  replaceOriginal?: boolean;
}

/** Every command by its own name. */
export class Commands extends Session {
  /** Lists what this build of MacPoly supports. */
  async capabilities(): Promise<CapabilitiesResult> {
    return (await this.command("capabilities")) as unknown as CapabilitiesResult;
  }

  /** Lists the objects in the project, one page at a time. */
  async objectsList(fields: ObjectsListFields = {}): Promise<ObjectsListResult> {
    return (await this.command("objects.list", fields)) as unknown as ObjectsListResult;
  }

  /** Reads one object's name, position, rotation, scale and parent. */
  async objectGet(fields: ObjectGetFields): Promise<ObjectGetResult> {
    return (await this.command("object.get", fields)) as unknown as ObjectGetResult;
  }

  /** Adds a basic shape around its origin. size is its width, height and depth in meters, with the height 0 for a plane or circle. Without it each is 2 m wide, and a cube, sphere, cylinder or cone is 2 m high. A torus is 2.5 m wide and 0.5 m high. */
  async objectAdd(fields: ObjectAddFields): Promise<ObjectAddResult> {
    return (await this.command("object.add", fields)) as unknown as ObjectAddResult;
  }

  /** Renames an object. */
  async objectRename(fields: ObjectRenameFields): Promise<void> {
    await this.command("object.rename", fields);
  }

  /** Moves, turns or scales an object. Values replace the current ones. degrees turn it around x, y and z, and rotation is a quaternion: give one of them. */
  async objectTransform(fields: ObjectTransformFields): Promise<void> {
    await this.command("object.transform", fields);
  }

  /** Puts an object under a parent, or takes it out when there is no parent. */
  async objectParent(fields: ObjectParentFields): Promise<void> {
    await this.command("object.parent", fields);
  }

  /** Shows or hides objects in the view. */
  async objectVisibility(fields: ObjectVisibilityFields): Promise<void> {
    await this.command("object.visibility", fields);
  }

  /** Locks objects so that they cannot be changed, or unlocks them. */
  async objectLock(fields: ObjectLockFields): Promise<void> {
    await this.command("object.lock", fields);
  }

  /** Moves objects into a collection. */
  async objectCollection(fields: ObjectCollectionFields): Promise<void> {
    await this.command("object.collection", fields);
  }

  /** Sets the same values on many objects. Settings that are left out stay as they are on each. Objects without that part are named in skipped. */
  async objectsSet(fields: ObjectsSetFields): Promise<ObjectsSetResult> {
    return (await this.command("objects.set", fields)) as unknown as ObjectsSetResult;
  }

  /** Puts a material on many objects, or changes the materials they have. A material changes on every object that uses it. */
  async objectsMaterial(fields: ObjectsMaterialFields): Promise<ObjectsMaterialResult> {
    return (await this.command("objects.material", fields)) as unknown as ObjectsMaterialResult;
  }

  /** Changes one kind of modifier on many objects. Index counts from 0 among those of that kind. */
  async objectsModifier(fields: ObjectsModifierFields): Promise<ObjectsModifierResult> {
    return (await this.command("objects.modifier", fields)) as unknown as ObjectsModifierResult;
  }

  /** Orders, groups and parents rows of the scene list: before or after another row, or inside a collection or object. Nothing moves in the scene. */
  async sceneArrange(fields: SceneArrangeFields): Promise<void> {
    await this.command("scene.arrange", fields);
  }

  /** Deletes objects and keeps their children. */
  async objectRemove(fields: ObjectRemoveFields): Promise<void> {
    await this.command("object.remove", fields);
  }

  /** Lists the collections in the project, one page at a time. */
  async collectionsList(fields: CollectionsListFields = {}): Promise<CollectionsListResult> {
    return (await this.command("collections.list", fields)) as unknown as CollectionsListResult;
  }

  /** Adds a collection, inside another one if you name it. */
  async collectionAdd(fields: CollectionAddFields): Promise<CollectionAddResult> {
    return (await this.command("collection.add", fields)) as unknown as CollectionAddResult;
  }

  /** Renames, moves, shows, hides or locks a collection. */
  async collectionSet(fields: CollectionSetFields): Promise<void> {
    await this.command("collection.set", fields);
  }

  /** Lists the selected objects. The last one is active. */
  async selectionGet(): Promise<SelectionGetResult> {
    return (await this.command("selection.get")) as unknown as SelectionGetResult;
  }

  /** Selects objects. The last one becomes active. */
  async selectionSet(fields: SelectionSetFields): Promise<SelectionSetResult> {
    return (await this.command("selection.set", fields)) as unknown as SelectionSetResult;
  }

  /** Reads one number, such as translation.x. */
  async propertyGet(fields: PropertyGetFields): Promise<PropertyGetResult> {
    return (await this.command("property.get", fields)) as unknown as PropertyGetResult;
  }

  /** Sets one number, such as translation.x. */
  async propertySet(fields: PropertySetFields): Promise<PropertySetResult> {
    return (await this.command("property.set", fields)) as unknown as PropertySetResult;
  }

  /** Reads the geometry of an object. */
  async meshRead(fields: MeshReadFields): Promise<MeshReadResult> {
    const result = await this.command("mesh.read", fields);
    return {
      ...result,
      positions: decode(result.positions, "f64"),
      counts: decode(result.counts, "u32"),
      indices: decode(result.indices, "u32"),
      uvs: decode(result.uvs, "f32"),
      colors: decode(result.colors, "f32"),
      materials: decode(result.materials, "u32"),
      edges: decode(result.edges, "u32"),
      edgeFlags: decode(result.edgeFlags, "u32"),
    } as unknown as MeshReadResult;
  }

  /** Adds an object with its own geometry. */
  async meshAdd(fields: MeshAddFields): Promise<MeshAddResult> {
    return (await this.command("mesh.add", fields)) as unknown as MeshAddResult;
  }

  /** Replaces the geometry of an object. */
  async meshReplace(fields: MeshReplaceFields): Promise<MeshReplaceResult> {
    return (await this.command("mesh.replace", fields)) as unknown as MeshReplaceResult;
  }

  /** Moves the points of a mesh without changing its faces. */
  async meshPositions(fields: MeshPositionsFields): Promise<void> {
    await this.command("mesh.positions", fields);
  }

  /** Runs one mesh operation, such as extrude or bevel, on part of a mesh. Pick the part in words with part. Which part, in words: top, bottom, left, right, front, back or sides, also with rim, as in "top rim". "vertical edges", "sharp edges", "open edges", "edges between top and sides", "faces facing up", "upper half", "above 80%", "material Oak", "group Lip", "bone Head", "near Handle within 0.02". Join with and, narrow with on, leave out with except. Front is +Z in the object's own axes. */
  async meshEdit(fields: MeshEditFields): Promise<MeshEditResult> {
    return (await this.command("mesh.edit", fields)) as unknown as MeshEditResult;
  }

  /** Brings a mesh down to a number of triangles and keeps its outline, maps, materials and bone weights. */
  async meshReduce(fields: MeshReduceFields): Promise<MeshReduceResult> {
    return (await this.command("mesh.reduce", fields)) as unknown as MeshReduceResult;
  }

  /** Lists the UV maps and color layers of a mesh. */
  async meshLayers(fields: MeshLayersFields): Promise<MeshLayersResult> {
    return (await this.command("mesh.layers", fields)) as unknown as MeshLayersResult;
  }

  /** Adds a UV map or color layer and makes it the one to edit. A UV map starts as a copy of the present one. */
  async meshAddLayer(fields: MeshAddLayerFields): Promise<MeshAddLayerResult> {
    return (await this.command("mesh.addLayer", fields)) as unknown as MeshAddLayerResult;
  }

  /** Renames or moves a UV map or color layer, or makes it the one to edit or to render. */
  async meshSetLayer(fields: MeshSetLayerFields): Promise<void> {
    await this.command("mesh.setLayer", fields);
  }

  /** Removes a UV map or color layer. */
  async meshRemoveLayer(fields: MeshRemoveLayerFields): Promise<void> {
    await this.command("mesh.removeLayer", fields);
  }

  /** Paints the colors that a mesh carries itself, along a line of places on its surface in world meters. No image or UV map is needed. Colors are linear. paletteColor names a color of the palette instead. wholeFaces gives each face one flat color. */
  async meshPaintColors(fields: MeshPaintColorsFields): Promise<MeshPaintColorsResult> {
    return (await this.command("mesh.paintColors", fields)) as unknown as MeshPaintColorsResult;
  }

  /** Fills a mesh, or some of its faces, with one linear color. */
  async meshFillColors(fields: MeshFillColorsFields): Promise<void> {
    await this.command("mesh.fillColors", fields);
  }

  /** Splits the faces of cloth or a soft body that has too few to bend. */
  async physicsRefine(fields: PhysicsRefineFields): Promise<PhysicsRefineResult> {
    return (await this.command("physics.refine", fields)) as unknown as PhysicsRefineResult;
  }

  /** Adds a light. The strength of a directional light is in lux and starts at 5. A point light starts at 50 and a spot at 80, in candela. An area light starts at 18, and is 2 m by 1.5 m. */
  async lightAdd(fields: LightAddFields): Promise<LightAddResult> {
    return (await this.command("light.add", fields)) as unknown as LightAddResult;
  }

  /** Changes a light. Settings that are left out stay as they are. */
  async lightSet(fields: LightSetFields): Promise<void> {
    await this.command("light.set", fields);
  }

  /** Adds a camera. Pictures use it from then on, unless active is false. */
  async cameraAdd(fields: CameraAddFields): Promise<CameraAddResult> {
    return (await this.command("camera.add", fields)) as unknown as CameraAddResult;
  }

  /** Changes a camera, or makes it the one that pictures use. Settings that are left out stay as they are. */
  async cameraSet(fields: CameraSetFields): Promise<void> {
    await this.command("camera.set", fields);
  }

  /** Points a light or a camera at a place. Other objects turn the side to it that faces away from you in the front view. */
  async objectLookAt(fields: ObjectLookAtFields): Promise<void> {
    await this.command("object.lookAt", fields);
  }

  /** Adds a box of smoke, fire or fog, on the ground unless you place it. Fog shows at once. Smoke and fire need an emitter and the tool volume_bake. */
  async volumeAdd(fields: VolumeAddFields): Promise<VolumeAddResult> {
    return (await this.command("volume.add", fields)) as unknown as VolumeAddResult;
  }

  /** Changes smoke, fire or fog. Settings that are left out stay as they are. With a new size, keep names sides of the box that stay in place. */
  async volumeSet(fields: VolumeSetFields): Promise<void> {
    await this.command("volume.set", fields);
  }

  /** Lets a mesh give off smoke or fire, or changes how it does. */
  async volumeEmitter(fields: VolumeEmitterFields): Promise<void> {
    await this.command("volume.emitter", fields);
  }

  /** Lets smoke or fire flow around a mesh. */
  async volumeObstacle(fields: VolumeObstacleFields): Promise<void> {
    await this.command("volume.obstacle", fields);
  }

  /** Takes a mesh out of the emitters and obstacles of smoke or fire. */
  async volumeRemoveSource(fields: VolumeRemoveSourceFields): Promise<void> {
    await this.command("volume.removeSource", fields);
  }

  /** Lets a mesh give off particles, or changes them. A starter sets everything at once, and settings change it further. */
  async particlesSet(fields: ParticlesSetFields): Promise<void> {
    await this.command("particles.set", fields);
  }

  /** Stops a mesh from giving off particles. */
  async particlesRemove(fields: ParticlesRemoveFields): Promise<void> {
    await this.command("particles.remove", fields);
  }

  /** Adds wind, a vortex, an attraction or turbulence. With nearID it stands beside that object, and wind blows toward it. */
  async forceAdd(fields: ForceAddFields): Promise<ForceAddResult> {
    return (await this.command("force.add", fields)) as unknown as ForceAddResult;
  }

  /** Changes a force, or turns an empty object into one. */
  async forceSet(fields: ForceSetFields): Promise<void> {
    await this.command("force.set", fields);
  }

  /** Makes a force a plain empty object again. */
  async forceRemove(fields: ForceRemoveFields): Promise<void> {
    await this.command("force.remove", fields);
  }

  /** Breaks a closed mesh into solid pieces that are ready for physics, and hides the original. */
  async shatterBreak(fields: ShatterBreakFields): Promise<ShatterBreakResult> {
    return (await this.command("shatter.break", fields)) as unknown as ShatterBreakResult;
  }

  /** Changes the strength or the mass of shattered pieces that hold together. Name a piece or the original. */
  async shatterSet(fields: ShatterSetFields): Promise<void> {
    await this.command("shatter.set", fields);
  }

  /** Deletes the pieces and brings the original back as it was. */
  async shatterRestore(fields: ShatterRestoreFields): Promise<ShatterRestoreResult> {
    return (await this.command("shatter.restore", fields)) as unknown as ShatterRestoreResult;
  }

  /** Lists the armatures in the project. */
  async rigsList(): Promise<RigsListResult> {
    return (await this.command("rigs.list")) as unknown as RigsListResult;
  }

  /** Puts objects on a bone, such as a sword in a hand. They stay where they are, move onto the bone when place is bone, or go into the closed hand when place is hand. */
  async objectAttachToBone(fields: ObjectAttachToBoneFields): Promise<ObjectAttachToBoneResult> {
    return (await this.command("object.attachToBone", fields)) as unknown as ObjectAttachToBoneResult;
  }

  /** Lets a bone take objects from a frame on. */
  async objectPickUp(fields: ObjectPickUpFields): Promise<ObjectPickUpResult> {
    return (await this.command("object.pickUp", fields)) as unknown as ObjectPickUpResult;
  }

  /** Lets go of objects from a frame on. They stay where they are at that frame. */
  async objectLetGo(fields: ObjectLetGoFields): Promise<ObjectLetGoResult> {
    return (await this.command("object.letGo", fields)) as unknown as ObjectLetGoResult;
  }

  /** Takes objects off their bone for the whole animation, and leaves them where they are at the frame. */
  async objectDetachFromBone(fields: ObjectDetachFromBoneFields): Promise<ObjectDetachFromBoneResult> {
    return (await this.command("object.detachFromBone", fields)) as unknown as ObjectDetachFromBoneResult;
  }

  /** Lists the bones, bone groups, saved poses, IK chains and driven shapes of an armature. */
  async rigGet(fields: RigGetFields): Promise<RigGetResult> {
    return (await this.command("rig.get", fields)) as unknown as RigGetResult;
  }

  /** Deletes an armature. Meshes bound to it keep their shape. */
  async rigRemove(fields: RigRemoveFields): Promise<void> {
    await this.command("rig.remove", fields);
  }

  /** Protects the weights of a bone from changes, or frees them. */
  async rigLockBone(fields: RigLockBoneFields): Promise<void> {
    await this.command("rig.lockBone", fields);
  }

  /** Reads which bones move each point of a mesh. joints and weights hold four numbers for each point, in the order of mesh.read, and joints counts the bones from 0. When points follow more than four bones, moreJoints and moreWeights hold four more numbers for each point. */
  async rigGetWeights(fields: RigGetWeightsFields): Promise<RigGetWeightsResult> {
    const result = await this.command("rig.getWeights", fields);
    return {
      ...result,
      joints: decode(result.joints, "u32"),
      weights: decode(result.weights, "f32"),
      moreJoints: decode(result.moreJoints, "u32"),
      moreWeights: decode(result.moreWeights, "f32"),
    } as unknown as RigGetWeightsResult;
  }

  /** Sets exact weights in the form that rig.getWeights gives. indices names some points, counted from 0, and the others keep theirs. Without it there are weights for every point. moreJoints and moreWeights are for points with five to eight bones, and leaving them out gives each point up to four. */
  async rigSetWeights(fields: RigSetWeightsFields): Promise<RigSetWeightsResult> {
    return (await this.command("rig.setWeights", fields)) as unknown as RigSetWeightsResult;
  }

  /** Takes bones away for a game, in one undo step. What they pulled on goes to the bones around them that move most alike, and every clip keeps its look. Without count, all the bones that are named go. With count, at most that many of them stay, and MacPoly removes the ones that show the least. shift says how far the surface moves at most, in meters, and is missing when no clip moves the armature. Bones that a goal, a grip or an attached object needs are refused. */
  async rigReduceBones(fields: RigReduceBonesFields): Promise<RigReduceBonesResult> {
    return (await this.command("rig.reduceBones", fields)) as unknown as RigReduceBonesResult;
  }

  /** Puts a bone under another bone without moving it. Leave parentBoneID out for a root bone. */
  async rigParentBone(fields: RigParentBoneFields): Promise<void> {
    await this.command("rig.parentBone", fields);
  }

  /** Copies a bone and those below it to the other side. */
  async rigMirrorBone(fields: RigMirrorBoneFields): Promise<RigMirrorBoneResult> {
    return (await this.command("rig.mirrorBone", fields)) as unknown as RigMirrorBoneResult;
  }

  /** Changes the groups that color and hide bones for the person who poses. ready adds groups for body, arms, legs and more next to the ones that are there, colors gives groups their colors while none has one, showAll shows every bone, and add, update and remove work on one group. bones replaces what is in the group. Hidden bones keep working. */
  async rigGroup(fields: RigGroupFields): Promise<RigGroupResult> {
    return (await this.command("rig.group", fields)) as unknown as RigGroupResult;
  }

  /** Deletes a saved pose. */
  async rigRemovePose(fields: RigRemovePoseFields): Promise<void> {
    await this.command("rig.removePose", fields);
  }

  /** Hands bones over to IK (value 1) or back to their own turns (value 0) without a jump. */
  async rigMatchIk(fields: RigMatchIkFields): Promise<void> {
    await this.command("rig.matchIK", fields);
  }

  /** Removes an IK chain. */
  async rigRemoveIk(fields: RigRemoveIkFields): Promise<void> {
    await this.command("rig.removeIK", fields);
  }

  /** Lets the turn of a bone bring in a shape. Without a rotation, the bone's present pose brings it in fully. Set enabled to false to stop. */
  async rigDriveShape(fields: RigDriveShapeFields): Promise<void> {
    await this.command("rig.driveShape", fields);
  }

  /** Adds a character with bones, weights, colors and ready moves. Its feet stay flat and do not slide. The detail goes from lowPoly, about 820 triangles, to highest, with separate fingers and about 250,000. The face gets shape keys with the names of ARKit, such as eyeBlinkLeft and jawOpen, unless expressions is false, and blinks by itself unless blinks is false. The faceStyle anime gives a drawn face on a grown-up body, which character.face can shape. From medium detail on, hands is full, with a bone for every finger joint, unless you choose simple. Colors are linear. */
  async characterAdd(fields: CharacterAddFields): Promise<CharacterAddResult> {
    return (await this.command("character.add", fields)) as unknown as CharacterAddResult;
  }

  /** Gives a character hair that follows its head and goes out to games with it, or changes hair that this command made. Use the ID of that hair to change it. Leave out what should stay. Locks are solid and suit low-poly characters, cards are strips with a picture of strands, and strands are fine hairs for pictures, which games do not get. Color is linear. twin_braids, flowing, layered, high_ponytail, ribbon_braids are drawn in layers of pointed locks and braids. The reply lists their layers, and layers changes them: {name, rename, like, remove, kind: locks, braid or bow, guides, traced, mirrored, ribbon, seed, locks, length, width, thickness, taper, fold, smoothing, bend, twist, curl, split, strays, spread, bunch, mess, depth, gaps, shine, plaits, lines, roundness, tuft}. A new name makes a layer from guides, or from the layer named in like. Braids and long locks get bones of their own. swing goes from 0, fixed to the head, to 1, and stiffness from 0, loose, to 1, springy. overEyes is how much of the eyes the hair may cover: at 0 every lock ends above them or bends around them, also on a head with other eyes, and 1 lets it fall as drawn. A new drawn style has 0.3. shineHeight is how high the band of light runs, from 0 over the fringe to 1 near the top, shineStrength how bright it is, from 0 like the hair to 1 white, and darkness how dark gaps, roots and undersides are, from 0 like the hair to 1 black. The band is as wide as shine says in each layer, and gaps opens dark gaps between its locks. ribbonColor colors the ribbons. Drawn hair starts with clean tones and ink lines, which material settings can change. A guide is a list of points [x, y, z] from root to tip. 1 is the height of the head, 0 its middle, x goes to its left, y up and z to the face. To draw hair after a picture, say in picture where its head stands: {center: [x, y] in pixels from the upper left corner, size: pixels from chin to crown, turn, nod, lean in degrees}. Then traced takes lines over the picture instead of guides, with points [x, y], [x, y, lift] or [x, y, lift, depth]. They lie lift over the skin, 0.1 unless given, or at a depth toward whoever looks, counted from the middle of the head, for hair that hangs free. locks: How many locks follow each guide. length: How long the hair is, as a share of its guides. 1 ends where they end. On a bow, sets the length of the tails. width: Half the width of a lock or braid, or the size of a bow. 1 is the height of the head. thickness: How thick a lock, braid or bow loop is. 1 is the height of the head. taper: 0 stays wide and closes in a short point, 1 narrows all the way. fold: Soften the bow loops, deepen the pleats and let one tail fall farther. smoothing: Round the turns of a lock and add detail along its curve. 0 follows the original guide. The root and tip stay in place. bend: How far a lock swings to one side and back on its way. twist: How often a lock turns around itself. A braid turns its front to one side instead: 0.25 is a quarter turn. curl: 0 is straight, 1 winds in ringlets. split: Into how many points the tip of a lock divides. strays: Fine strands that leave each guide and go their own way. spread: How far the locks of a guide lie apart at the root. bunch: How far the locks of a guide come together at the tip. mess: How far the locks differ in length and place. depth: How much of the hair takes the darker tone: roots, undersides and locks below others. gaps: How wide the dark gaps between locks are. They begin wide at the root and run out toward the tip. shine: How tall the band of light across the locks is. 0 leaves it out. plaits: How often the strands of a braid cross. lines: How densely fine drawn lines run along each strand of a braid. They add no triangles. roundness: How round the links of a braid are. 0 takes the fewest triangles, for games, and 1 is for pictures from close by. tuft: How long the loose end of a braid is. 1 is the height of the head. */
  async characterHair(fields: CharacterHairFields): Promise<CharacterHairResult> {
    return (await this.command("character.hair", fields)) as unknown as CharacterHairResult;
  }

  /** Shapes the face of a character that was added with faceStyle anime, or gives it a look. Changes made by hand stay. Each setting goes from -1 to 1, and 0 is the plain style. The settings are faceLength, faceWidth, jaw, chin, cheeks, definition, eyeWidth, eyeHeight, eyeTilt, eyeSpacing, eyeLevel, upperLid, lashes, lashTips, lowerLashes, iris, highlight, browHeight, browTilt, browArch, browThickness, noseSize, noseLevel, noseShade, mouthWidth, mouthLevel, lips, lipColor, blush. A preset is a face to start from, and the settings change it further. What is not named stays, unless reset or a preset is given. The amount of a look goes from 0 to 1. */
  async characterFace(fields: CharacterFaceFields): Promise<CharacterFaceResult> {
    return (await this.command("character.face", fields)) as unknown as CharacterFaceResult;
  }

  /** Lets a face blink by itself about every four seconds, or stops it with enabled set to false. The mesh needs a shape that closes the eyes, with blink in its name. New characters blink already. */
  async characterBlink(fields: CharacterBlinkFields): Promise<CharacterBlinkResult> {
    return (await this.command("character.blink", fields)) as unknown as CharacterBlinkResult;
  }

  /** Gathers cloth into folds around a character: a layered skirt at the waist, a frilled collar at the neck, puffed sleeves, or cuffs at the wrists. It fits every body and its clothes, and moves with the bones. Put clothes on first. Use the ID of a ruffle to change it, and leave out what should stay. Settings: style (layeredSkirt, cardSkirt, overskirt, heavyCloth, coatTails, collar, sleeves, cuffs, a finished look to begin with), layers (1 to 8), length (0.3 to 2), fullness (1.1 to 4), depth (0 to 1), evenness (0 to 1), flare (0 to 1), rise (0 to 0.8), opening (0 to 0.92), points (0 to 1), facing (-180 to 180), slit (0 to 0.9), spread (0.15 to 1), top (0.15 to 0.8), start (-0.5 to 3), lift (0 to 1), swirl (-1 to 1), gathers (0 to 1), creases (0 to 1), waves (0 to 1), laceDepth (0.2 to 1.5), bloomersLength (0.8 to 1.9), tails (0 to 0.9), border (0 to 1), over (0 to 9), swing (0 to 1), stiffness (0 to 1), symbolSize (0.5 to 1.4), symbolRows (0 to 1), edge (plain, folded, lace), print (none, cardSuits, trim, dots, stripes, checks), symbols (texts such as heart 1 -20 0.5 0.8 for the symbol, its tier, angle, height and size), stitches (true or false), bloomers (true or false, short ones under a skirt that keep hips and upper thighs covered), color and trim (linear red, green, blue), seed, and triangles as a limit, where 0 takes it away. */
  async characterRuffle(fields: CharacterRuffleFields): Promise<CharacterRuffleResult> {
    return (await this.command("character.ruffle", fields)) as unknown as CharacterRuffleResult;
  }

  /** Poses the fingers of a character with full hands, or closes them around the object gripID until each finger touches it. pose is blended with toward by amount, from 0 to 1. curl, spread and thumb go on top, from -1 to 1. Without a clip the pose holds in the still pose and in every clip that moves these fingers. With a clip and a frame it sets one key. With gripID the palm goes to the object first: what a hand carries settles into it and keeps its direction, and to anything else the hand moves with its arm. The pose hip lays the palm on the side of the waist, in the clip, or in the still pose without one. wrist false moves only the fingers. grasp says how to hold gripID: pinch between the tips of thumb and index finger, between with index and middle finger, around with the whole hand, or auto, which pinches what is thinner than about a centimeter. With a pinch, curl and spread move only the free fingers. */
  async characterHands(fields: CharacterHandsFields): Promise<CharacterHandsResult> {
    return (await this.command("character.hands", fields)) as unknown as CharacterHandsResult;
  }

  /** Dresses a character in clothes that fit its body, bend with it and go out to games with it. Name an outfit, or pieces: trousers, shirt, boots, jacket, hat, gloves. What it wears already stays on, unless replace is true. The settings change the pieces that are named, or all it wears. bootShape heeled gives boots a block heel, a slim ankle and a worn toe. shirtShape blouse gives a shirt a tucked hem and gathered button front. Colors are linear. */
  async characterDress(fields: CharacterDressFields): Promise<CharacterDressResult> {
    return (await this.command("character.dress", fields)) as unknown as CharacterDressResult;
  }

  /** Puts belts, straps, cuffs and boot lacing on a character, over its clothes. They bend with it and go out to games with it. Dress it first. strapSet adds a ready set. strap adds one strap, or changes the one that id names; an unused id becomes the new strap's. What is left out stays. remove takes off that strap, or all. strap is {name, form, part, height, span, sweep, tilt, lean, turn, points, closed, width, thickness, edge, overlap, holes, stitched, eyelets, bow, panels, dip, fittings, leather, metal, thread, detail}. form is strap or lacing or corset or sole. part is neck, chest, waist, hips, corset, left_upper_arm, right_upper_arm, left_forearm, right_forearm, left_shoulder, right_shoulder, left_foot, right_foot, left_thigh, right_thigh, left_shin, right_shin. height goes from 0 to 1 up the part. span 0 goes around the part, and more goes up along it, which a lacing needs. Over a shoulder, span is how far down both ends reach. sweep 360 closes, and fewer degrees leave a strap open around turn. A corset has panels, and dip is how far its lower edge comes to a point in front. The width of a corset or a sole is its height. turn is where it closes, in degrees from the front toward the left. Sizes are in meters. fittings are {kind, place, size, count, spacing}, with place from 0 to 1 along the strap and kind buckle, loop, rivet, ring, pouch, vial, key, watch, tail. Colors look like #6b4a2f. Each hanging piece turns on a bone of its own, named under hooks. */
  async characterStrap(fields: CharacterStrapFields): Promise<CharacterStrapResult> {
    return (await this.command("character.strap", fields)) as unknown as CharacterStrapResult;
  }

  /** Gives an armature of a person ready moves, worked out for its own legs: idle, walk, run, jump, attack, frontFlip, backFlip, sideFlip, wave, nod, shakeHead, point, cheer, sitDown, talk, dance, swordReady, swordSlash, twoHandReady, twoHandChop, bowReady, bowShot, staffReady, staffStrike, shoulderCarry, carryWalk, rifleReady, rifleAim, rifleFire, rifleReload, rifleRun, pistolReady, pistolAim, pistolFire, pistolReload, pistolRun. Leave moves out for the first five. The clip of sitDown stays seated, and its seat is how high a chair has to be and how far behind, in meters. Weapon moves also return the grip: where a handle goes in the right hand. Gun moves return gunGrip: how the gun lies in the hand and where its parts are, in meters. */
  async characterMoves(fields: CharacterMovesFields): Promise<CharacterMovesResult> {
    return (await this.command("character.moves", fields)) as unknown as CharacterMovesResult;
  }

  /** Makes a rifle or a pistol that fits a character, puts it in its right hand and writes its moves: ready, aim, fire, reload and run. The bolt or slide and the magazine move in the clips. Give three new IDs: for the gun, its bolt or slide, and its magazine. A gun of this kind in the hand is used again, and a gun of the other kind is hidden. */
  async characterGun(fields: CharacterGunFields): Promise<CharacterGunResult> {
    return (await this.command("character.gun", fields)) as unknown as CharacterGunResult;
  }

  /** Adds a four-legged animal with bones, weights, colors and moves. The dog, the horse and the deer are one body with other numbers, so set some to get another animal. Lengths are shares of the shoulder height, and angles are in degrees. Colors are linear. */
  async animalAdd(fields: AnimalAddFields): Promise<AnimalAddResult> {
    return (await this.command("animal.add", fields)) as unknown as AnimalAddResult;
  }

  /** Changes the shape, size or colors of an animal from animal.add. What you leave out stays. Naming an animal starts from its usual numbers. The place, the bones, the materials and the clips stay, and its moves are made again for the new legs. */
  async animalShape(fields: AnimalShapeFields): Promise<AnimalShapeResult> {
    return (await this.command("animal.shape", fields)) as unknown as AnimalShapeResult;
  }

  /** Gives an animal from animal.add its moves, worked out for its own legs: idle, walk, trot, run, turnLeft, turnRight. Leave moves out for all of them. */
  async animalMoves(fields: AnimalMovesFields): Promise<AnimalMovesResult> {
    return (await this.command("animal.moves", fields)) as unknown as AnimalMovesResult;
  }

  /** Tells how fast a game has to move the character in each clip, and finds sliding feet, loops that jump, flights that fall too fast or too slowly, and gaps at joints. */
  async motionCheck(fields: MotionCheckFields): Promise<MotionCheckResult> {
    return (await this.command("motion.check", fields)) as unknown as MotionCheckResult;
  }

  /** Brings a clip of one armature to another with other proportions, bone names or rest pose. Planted feet stay planted. Bones are matched on their own. Correct them with bones and sourceBones, one for one. */
  async motionTransfer(fields: MotionTransferFields): Promise<MotionTransferResult> {
    return (await this.command("motion.transfer", fields)) as unknown as MotionTransferResult;
  }

  /** Moves keys in time by frames, and in value by an amount. Rotation counts in degrees. Choose keys by owner, curve, ID or frames, or leave all of these out for the whole clip. */
  async keyMove(fields: KeyMoveFields = {}): Promise<void> {
    await this.command("key.move", fields);
  }

  /** Stretches the time between keys about a frame that stays in place. A factor of 2 is half the speed. */
  async keyScale(fields: KeyScaleFields): Promise<void> {
    await this.command("key.scale", fields);
  }

  /** Turns the curve handle on one side of one key. The slope is units a second, and the weight is the share of the segment it spans. */
  async keyHandle(fields: KeyHandleFields): Promise<void> {
    await this.command("key.handle", fields);
  }

  /** Deletes keys. Choose them by owner, curve, ID or frames. */
  async keyRemove(fields: KeyRemoveFields = {}): Promise<void> {
    await this.command("key.remove", fields);
  }

  /** Sets, copies, cuts or duplicates keys, eases them, or changes what a curve does between and outside its keys. insert puts a key at frame on one curve, or on a channel of its owner: position, rotation, scale or a single value such as lightIntensity. */
  async curveEdit(fields: CurveEditFields): Promise<CurveEditResult> {
    return (await this.command("curve.edit", fields)) as unknown as CurveEditResult;
  }

  /** Adds, changes or removes a timeline marker. From a marker with a camera on, the shot uses that camera. */
  async markerEdit(fields: MarkerEditFields): Promise<void> {
    await this.command("marker.edit", fields);
  }

  /** Renames a clip or changes its first and last frame. A loop key right after the end moves along. */
  async clipSet(fields: ClipSetFields = {}): Promise<void> {
    await this.command("clip.set", fields);
  }

  /** Lists the steps that finish renders: color, glow, masks and blending. Each node comes with its settings and place. */
  async compositeGet(): Promise<CompositeGetResult> {
    return (await this.command("composite.get")) as unknown as CompositeGetResult;
  }

  /** Replaces the compositing with a ready look and uses it in renders, unless that was switched off. Object in Color keeps the color of the given objects. Looks with distance start that many meters from the camera, or 5. */
  async compositeLook(fields: CompositeLookFields): Promise<void> {
    await this.command("composite.look", fields);
  }

  /** Adds a step where it has an effect right away: after one node, or before the finished picture. With fromID only that node is connected to it. compositeOperations lists the operations and their settings. */
  async compositeAdd(fields: CompositeAddFields): Promise<CompositeAddResult> {
    return (await this.command("composite.add", fields)) as unknown as CompositeAddResult;
  }

  /** Changes a step. Settings that are left out stay as they are. objectIDs and materialIDs choose what a mask covers. */
  async compositeSet(fields: CompositeSetFields): Promise<void> {
    await this.command("composite.set", fields);
  }

  /** Chooses what a source or mask reads: an image of the project, or a render by another camera, scene or view layer. Without any, the shot. */
  async compositeSource(fields: CompositeSourceFields): Promise<void> {
    await this.command("composite.source", fields);
  }

  /** Connects, copies, mutes or removes steps, chooses the finished picture, or decides whether renders use the compositing. colorsLikeScene gives the picture the exposure and tone mapping of the scene, colorsAsInFile leaves the colors of images as they are. connect goes from fromID to nodeID, and disconnect without input frees every input. */
  async compositeEdit(fields: CompositeEditFields): Promise<void> {
    await this.command("composite.edit", fields);
  }

  /** Lists the materials in the project, one page at a time. */
  async materialsList(fields: MaterialsListFields = {}): Promise<MaterialsListResult> {
    return (await this.command("materials.list", fields)) as unknown as MaterialsListResult;
  }

  /** Lists the images in the project, one page at a time. */
  async imagesList(fields: ImagesListFields = {}): Promise<ImagesListResult> {
    return (await this.command("images.list", fields)) as unknown as ImagesListResult;
  }

  /** Lists the material in each slot of an object. An empty slot is null. */
  async materialSlots(fields: MaterialSlotsFields): Promise<MaterialSlotsResult> {
    return (await this.command("material.slots", fields)) as unknown as MaterialSlotsResult;
  }

  /** Adds a material. */
  async materialAdd(fields: MaterialAddFields): Promise<MaterialAddResult> {
    return (await this.command("material.add", fields)) as unknown as MaterialAddResult;
  }

  /** Renames a material or changes its settings. materials.list shows the IDs. */
  async materialSet(fields: MaterialSetFields): Promise<void> {
    await this.command("material.set", fields);
  }

  /** Makes a copy of a material. */
  async materialCopy(fields: MaterialCopyFields): Promise<MaterialCopyResult> {
    return (await this.command("material.copy", fields)) as unknown as MaterialCopyResult;
  }

  /** Deletes a material that no object uses. */
  async materialRemove(fields: MaterialRemoveFields): Promise<void> {
    await this.command("material.remove", fields);
  }

  /** Deletes every material that no object uses. */
  async materialsRemoveUnused(): Promise<MaterialsRemoveUnusedResult> {
    return (await this.command("materials.removeUnused")) as unknown as MaterialsRemoveUnusedResult;
  }

  /** Puts a material on an object. */
  async materialAssign(fields: MaterialAssignFields): Promise<void> {
    await this.command("material.assign", fields);
  }

  /** Empties a material slot of an object. */
  async materialUnassign(fields: MaterialUnassignFields): Promise<void> {
    await this.command("material.unassign", fields);
  }

  /** Uses an image that is already in the project as a texture. */
  async materialTexture(fields: MaterialTextureFields): Promise<void> {
    await this.command("material.texture", fields);
  }

  /** Removes a texture from a material. */
  async materialClearTexture(fields: MaterialClearTextureFields): Promise<void> {
    await this.command("material.clearTexture", fields);
  }

  /** Reads the palette of the project: its colors, its looks and what follows them. */
  async paletteGet(): Promise<PaletteGetResult> {
    return (await this.command("palette.get")) as unknown as PaletteGetResult;
  }

  /** Changes the palette of the project, and everything that follows it, in one step. look chooses the look that shows. swatches are {name, color, roughness, metallic, looks: [{look, color}], rename, remove}, with colors such as #6b4a2f. looks are {name, like, rename, remove}. links are {material, color}, by name. fills are {object, color, faces}. collect gathers the colors that the project has. remove takes the palette away. */
  async paletteEdit(fields: PaletteEditFields = {}): Promise<PaletteEditResult> {
    return (await this.command("palette.edit", fields)) as unknown as PaletteEditResult;
  }

  /** Gives several textured objects one material with one shared set of images and a new UV map, looking the same as before. Materials that cannot be one, such as with another clear coat, get a set of their own, also when they are on one object. */
  async texturesCombine(fields: TexturesCombineFields): Promise<TexturesCombineResult> {
    return (await this.command("textures.combine", fields)) as unknown as TexturesCombineResult;
  }

  /** Draws what detailed objects show into one set of images for their low-poly copies. Low-poly materials that cannot be one, such as glass and metal, get a set each. Each pair is {low: id, high: [ids]}. */
  async texturesBake(fields: TexturesBakeFields): Promise<TexturesBakeResult> {
    return (await this.command("textures.bake", fields)) as unknown as TexturesBakeResult;
  }

  /** Traces the light and shadow that fall on objects and draws them into one image with a second UV map, as games want it. The colors stay as they are. */
  async texturesBakeLight(fields: TexturesBakeLightFields): Promise<TexturesBakeLightResult> {
    return (await this.command("textures.bakeLight", fields)) as unknown as TexturesBakeLightResult;
  }

  /** Traces the light and shadow that fall on objects and keeps them in the points of their meshes, without an image or a second UV map. Shadows are only as fine as the points. The settings are samples and bounces. */
  async texturesBakePointLight(fields: TexturesBakePointLightFields): Promise<TexturesBakePointLightResult> {
    return (await this.command("textures.bakePointLight", fields)) as unknown as TexturesBakePointLightResult;
  }

  /** Takes baked light away again, from images with their UV map and from points. */
  async texturesRemoveLight(fields: TexturesRemoveLightFields): Promise<void> {
    await this.command("textures.removeLight", fields);
  }

  /** Lists the modifiers of an object, first to last. */
  async modifiersList(fields: ModifiersListFields): Promise<ModifiersListResult> {
    return (await this.command("modifiers.list", fields)) as unknown as ModifiersListResult;
  }

  /** Adds a modifier to an object. */
  async modifierAdd(fields: ModifierAddFields): Promise<ModifierAddResult> {
    return (await this.command("modifier.add", fields)) as unknown as ModifierAddResult;
  }

  /** Changes a modifier. Settings that are left out stay as they are. */
  async modifierSet(fields: ModifierSetFields): Promise<void> {
    await this.command("modifier.set", fields);
  }

  /** Moves a modifier to another place in the list. */
  async modifierMove(fields: ModifierMoveFields): Promise<void> {
    await this.command("modifier.move", fields);
  }

  /** Removes a modifier. */
  async modifierRemove(fields: ModifierRemoveFields): Promise<void> {
    await this.command("modifier.remove", fields);
  }

  /** Makes a modifier, and those above it, part of the mesh. */
  async modifierApply(fields: ModifierApplyFields): Promise<ModifierApplyResult> {
    return (await this.command("modifier.apply", fields)) as unknown as ModifierApplyResult;
  }

  /** Lists the geometry nodes of an object. */
  async graphGet(fields: GraphGetFields): Promise<GraphGetResult> {
    return (await this.command("graph.get", fields)) as unknown as GraphGetResult;
  }

  /** Turns one geometry node off or on. */
  async graphMute(fields: GraphMuteFields): Promise<void> {
    await this.command("graph.mute", fields);
  }

  /** Removes the geometry nodes of an object. */
  async graphClear(fields: GraphClearFields): Promise<void> {
    await this.command("graph.clear", fields);
  }
}

/** The project's scene, on a copy that belongs to this script. */
export class Scene extends Commands {
  /** Adds a cube, plane, sphere, cylinder, cone, torus, circle or geoSphere. Each is 2 m wide. */
  async add(name: string, shape: "cube" | "plane" | "sphere" | "cylinder" | "cone" | "torus" | "circle" | "geoSphere", place?: Place & { size?: Vector }): Promise<SceneObject> {
    const made = new SceneObject(newID(), this);
    await this.objectAdd({ id: made.id, meshID: newID(), name, primitive: shape, size: place?.size });
    if (place && (place.position || place.rotation || place.degrees || place.scale)) await made.place(place);
    return made;
  }

  /** Adds an object with its own geometry. */
  async addMesh(name: string, geometry: Geometry): Promise<SceneObject> {
    const made = new SceneObject(newID(), this);
    await this.meshAdd({ id: made.id, meshID: newID(), name, ...pack(geometry) });
    return made;
  }

  /** Adds a material. */
  async addMaterial(name: string, settings?: MaterialSettings): Promise<Material> {
    const made = new Material(newID(), this);
    await this.materialAdd({ materialID: made.id, name, settings });
    return made;
  }

  /** Adds a light: directional, point, spot or area. It looks at the middle of the scene. */
  async addLight(name: string, kind: "directional" | "point" | "spot" | "area", options: LightSettings & { position?: Vector; lookAt?: Vector } = {}): Promise<SceneObject> {
    const { position, lookAt, ...settings } = options;
    const made = new SceneObject(newID(), this);
    await this.lightAdd({ id: made.id, name, kind, settings, translation: position, lookAt });
    return made;
  }

  /** Adds a camera that pictures use from then on. It looks at the middle of the scene. */
  async addCamera(name: string, options: CameraSettings & { position?: Vector; lookAt?: Vector } = {}): Promise<SceneObject> {
    const { position, lookAt, ...settings } = options;
    const made = new SceneObject(newID(), this);
    await this.cameraAdd({ id: made.id, name, settings, translation: position, lookAt });
    return made;
  }

  /** Every object, with its name. */
  async objects(): Promise<Named<SceneObject>[]> {
    return named(await pages(async (page) => this.objectsList(page).then((found) => ({ total: found.total, records: found.objects }))), (id) => new SceneObject(id, this));
  }

  /** Every material, with its name. */
  async materials(): Promise<Named<Material>[]> {
    return named(await pages(async (page) => this.materialsList(page).then((found) => ({ total: found.total, records: found.materials }))), (id) => new Material(id, this));
  }

  /** The one object with this name. */
  async find(name: string): Promise<SceneObject> {
    const id = only(await pages(async (page) => this.objectsList(page).then((found) => ({ total: found.total, records: found.objects }))), "object", name);
    return new SceneObject(id, this);
  }

  /** The one material with this name. */
  async findMaterial(name: string): Promise<Material> {
    const id = only(await pages(async (page) => this.materialsList(page).then((found) => ({ total: found.total, records: found.materials }))), "material", name);
    return new Material(id, this);
  }

  /** Adds a collection. */
  async addCollection(name: string): Promise<Collection> {
    const made = new Collection(newID(), this);
    await this.collectionAdd({ collectionID: made.id, name });
    return made;
  }

  /** Every collection, with its name. */
  async collections(): Promise<Named<Collection>[]> {
    return named(await pages(async (page) => this.collectionsList(page).then((found) => ({ total: found.total, records: found.collections }))), (id) => new Collection(id, this));
  }

  /** The one collection with this name. */
  async findCollection(name: string): Promise<Collection> {
    const id = only(await pages(async (page) => this.collectionsList(page).then((found) => ({ total: found.total, records: found.collections }))), "collection", name);
    return new Collection(id, this);
  }

  /** Deletes every material that no object uses. */
  async removeUnusedMaterials(): Promise<void> {
    await this.materialsRemoveUnused();
  }

  /** The selected objects. The last one is active. */
  async selection(): Promise<SceneObject[]> {
    return (await this.selectionGet()).ids.map((id) => new SceneObject(id, this));
  }

  /** Selects objects. The last one becomes active. */
  async select(objects: readonly SceneObject[]): Promise<void> {
    await this.selectionSet({ ids: objects.map((item) => item.id) });
  }
}

/** A thing with a place in the scene. */
export class SceneObject {
  readonly id: string;
  readonly scene: Scene;
  constructor(id: string, scene: Scene) {
    this.id = id;
    this.scene = scene;
  }

  /** The shape of an object. */
  get mesh(): Mesh {
    return new Mesh(this);
  }

  /** Its name, position, rotation, scale and parent. */
  async read(): Promise<ObjectGetResult> {
    return this.scene.objectGet({ id: this.id });
  }

  /** Moves, turns or scales it. Parts that are left out stay as they are. */
  async place(place: Place): Promise<void> {
    await this.scene.objectTransform({ id: this.id, degrees: place.degrees, translation: place.position, rotation: place.rotation, scale: place.scale });
  }

  /** Points it at a place. Lights and cameras shine and look there. */
  async lookAt(point: Vector): Promise<void> {
    await this.scene.objectLookAt({ id: this.id, lookAt: point });
  }

  /** Changes a light. Settings that are left out stay as they are. */
  async changeLight(settings: LightSettings): Promise<void> {
    await this.scene.lightSet({ id: this.id, settings });
  }

  /** Changes a camera. Settings that are left out stay as they are. */
  async changeCamera(settings: CameraSettings): Promise<void> {
    await this.scene.cameraSet({ id: this.id, settings });
  }

  /** Changes its name. */
  async rename(name: string): Promise<void> {
    await this.scene.objectRename({ id: this.id, name });
  }

  /** Shows or hides it in the view. */
  async show(visible: boolean): Promise<void> {
    await this.scene.objectVisibility({ ids: [this.id], visible });
  }

  /** Locks it so that it cannot be changed, or unlocks it. */
  async lock(locked: boolean): Promise<void> {
    await this.scene.objectLock({ ids: [this.id], locked });
  }

  /** Moves it into a collection. */
  async setCollection(collection: Collection): Promise<void> {
    await this.scene.objectCollection({ ids: [this.id], collectionID: collection.id });
  }

  /** Puts it under a parent without moving it. */
  async setParent(parent: SceneObject): Promise<void> {
    await this.scene.objectParent({ id: this.id, parentID: parent.id });
  }

  /** Takes it out of its parent without moving it. */
  async clearParent(): Promise<void> {
    await this.scene.objectParent({ id: this.id });
  }

  /** Puts a material in the first slot. */
  async setMaterial(material: Material): Promise<void> {
    await this.scene.materialAssign({ id: this.id, materialID: material.id });
  }

  /** Empties the first material slot. */
  async clearMaterial(): Promise<void> {
    await this.scene.materialUnassign({ id: this.id });
  }

  /** Its modifiers, first to last, with their names. */
  async modifiers(): Promise<Named<Modifier>[]> {
    return named((await this.scene.modifiersList({ id: this.id })).modifiers, (id) => new Modifier(id, this));
  }

  /** Deletes it and keeps its children. */
  async remove(): Promise<void> {
    await this.scene.objectRemove({ ids: [this.id] });
  }

  /** Adds a modifier after the others. Repeats the object. */
  async addArray(settings: ArrayModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "array", settings });
    return made;
  }

  /** Adds a modifier after the others. Rounds edges or corners. */
  async addBevel(settings: BevelModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "bevel", settings });
    return made;
  }

  /** Adds a modifier after the others. Builds a round body around the edges. */
  async addBody(settings: BodyModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "body", settings });
    return made;
  }

  /** Adds a modifier after the others. Adds, cuts out or keeps the overlap with another object. */
  async addBoolean(settings: BooleanModifier): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "boolean", settings });
    return made;
  }

  /** Adds a modifier after the others. Lets the faces appear one after another. */
  async addBuild(settings: BuildModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "build", settings });
    return made;
  }

  /** Adds a modifier after the others. Bends the object along a curve. */
  async addCurve(settings: CurveModifier): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "curve", settings });
    return made;
  }

  /** Adds a modifier after the others. Repeats the object along a curve. */
  async addCurveArray(settings: CurveArrayModifier): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "curveArray", settings });
    return made;
  }

  /** Adds a modifier after the others. Reduces the number of faces. */
  async addDecimate(settings: DecimateModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "decimate", settings });
    return made;
  }

  /** Adds a modifier after the others. Roughens the surface with noise. */
  async addDisplace(settings: DisplaceModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "displace", settings });
    return made;
  }

  /** Adds a modifier after the others. Moves with another object, such as clothing with a body. */
  async addFollow(settings: FollowModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "follow", settings });
    return made;
  }

  /** Adds a modifier after the others. Leaves out part of the mesh. */
  async addHide(settings: HideModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "hide", settings });
    return made;
  }

  /** Adds a modifier after the others. Mirrors the object. */
  async addMirror(settings: MirrorModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "mirror", settings });
    return made;
  }

  /** Adds a modifier after the others. Places pictures on the object as a projector would. */
  async addProject(settings: ProjectModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "project", settings });
    return made;
  }

  /** Adds a modifier after the others. Raises the surface by the brightness of a picture. */
  async addRelief(settings: ReliefModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "relief", settings });
    return made;
  }

  /** Adds a modifier after the others. Rebuilds the surface with even faces. */
  async addRemesh(settings: RemeshModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "remesh", settings });
    return made;
  }

  /** Adds a modifier after the others. Sweeps the object around an axis. */
  async addScrew(settings: ScrewModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "screw", settings });
    return made;
  }

  /** Adds a modifier after the others. Pulls the object onto another surface. */
  async addShrinkwrap(settings: ShrinkwrapModifier): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "shrinkwrap", settings });
    return made;
  }

  /** Adds a modifier after the others. Twists, bends or tapers the object. */
  async addSimpleDeform(settings: SimpleDeformModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "simpleDeform", settings });
    return made;
  }

  /** Adds a modifier after the others. Evens out the surface. */
  async addSmooth(settings: SmoothModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "smooth", settings });
    return made;
  }

  /** Adds a modifier after the others. Gives thin surfaces a thickness. */
  async addSolidify(settings: SolidifyModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "solidify", settings });
    return made;
  }

  /** Adds a modifier after the others. Bends the object between two others, like a cable. */
  async addSpan(settings: SpanModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "span", settings });
    return made;
  }

  /** Adds a modifier after the others. Makes the surface smooth and round. */
  async addSubdivide(settings: SubdivideModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "subdivide", settings });
    return made;
  }

  /** Adds a modifier after the others. Copies surface data from another object. */
  async addTransfer(settings: TransferModifier): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "transfer", settings });
    return made;
  }

  /** Adds a modifier after the others. Splits faces into triangles. */
  async addTriangulate(settings: TriangulateModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "triangulate", settings });
    return made;
  }

  /** Adds a modifier after the others. Makes waves or ripples that move with time. */
  async addWaves(settings: WavesModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "waves", settings });
    return made;
  }

  /** Adds a modifier after the others. Improves shading on large flat faces. */
  async addWeightedNormal(settings: WeightedNormalModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "weightedNormal", settings });
    return made;
  }

  /** Adds a modifier after the others. Merges points that are close together. */
  async addWeld(settings: WeldModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "weld", settings });
    return made;
  }

  /** Adds a modifier after the others. Turns edges into thin bars. */
  async addWireframe(settings: WireframeModifier = {}): Promise<Modifier> {
    const made = new Modifier(newID(), this);
    await this.scene.modifierAdd({ id: this.id, modifierID: made.id, kind: "wireframe", settings });
    return made;
  }
}

/** The shape of an object. */
export class Mesh {
  readonly object: SceneObject;
  constructor(object: SceneObject) {
    this.object = object;
  }

  /** Its points and faces. */
  async read(): Promise<Geometry> {
    return unpack(await this.object.scene.meshRead({ id: this.object.id }));
  }

  /** Gives it other points and faces. */
  async replace(geometry: Geometry): Promise<void> {
    await this.object.scene.meshReplace({ id: this.object.id, ...pack(geometry) });
  }

  /** Brings it down to a number of triangles. Vertex groups or bones named in protect keep more detail. */
  async reduce(triangles: number, protect?: readonly string[], protection?: number, symmetric?: boolean): Promise<void> {
    await this.object.scene.meshReduce({ id: this.object.id, triangles, protect, protection, symmetric });
  }

  /** Rounds or cuts off edges. */
  async bevel(parts: Parts, settings: BevelSettings): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "bevel", ...parts, settings });
  }

  /** Joins two open borders with new faces. */
  async bridge(parts: Parts, settings: BridgeSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "bridge", ...parts, settings });
  }

  /** Removes seam marks. */
  async clearSeam(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "clearSeam", ...parts });
  }

  /** Removes sharp marks. */
  async clearSharp(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "clearSharp", ...parts });
  }

  /** Cuts along points on the surface. */
  async cut(settings: CutSettings): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "cut", settings });
  }

  /** Deletes parts of the mesh. */
  async delete(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "delete", ...parts });
  }

  /** Removes edges and joins the faces beside them. */
  async dissolve(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "dissolve", ...parts });
  }

  /** Removes points and joins the faces around them. */
  async dissolveVertices(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "dissolveVertices", ...parts });
  }

  /** Pulls faces out or pushes them in. */
  async extrude(parts: Parts, settings: ExtrudeSettings): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "extrude", ...parts, settings });
  }

  /** Closes an open border with a face. */
  async fill(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "fill", ...parts });
  }

  /** Turns faces inside out. */
  async flipNormals(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "flipNormals", ...parts });
  }

  /** Fills one even boundary loop with quads. Span sets the columns (0 fits automatically). Offset turns the grid by edges. Set simple to false for Smooth Boundary Blend. */
  async gridFill(parts: Parts, settings: GridFillSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "gridFill", ...parts, settings });
  }

  /** Makes smaller faces inside faces. Faces that lie in one plane share a border, or each gets its own with individual. */
  async inset(parts: Parts, settings: InsetSettings): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "inset", ...parts, settings });
  }

  /** Adds rings of edges across a strip of faces. */
  async loopCut(parts: Parts, settings: LoopCutSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "loopCut", ...parts, settings });
  }

  /** Marks edges as seams for unwrapping. */
  async markSeam(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "markSeam", ...parts });
  }

  /** Marks edges as sharp. */
  async markSharp(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "markSharp", ...parts });
  }

  /** Merges points into one. */
  async merge(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "merge", ...parts });
  }

  /** Splits faces into triangles around their centers. */
  async poke(parts: Parts, settings: PokeSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "poke", ...parts, settings });
  }

  /** Points all faces outward. */
  async recalculateNormals(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "recalculateNormals", ...parts });
  }

  /** Turns part of a mesh, in scene space. */
  async rotate(parts: Parts, settings: RotateSettings): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "rotate", ...parts, settings });
  }

  /** Scales part of a mesh, in scene space. */
  async scale(parts: Parts, settings: ScaleSettings): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "scale", ...parts, settings });
  }

  /** Shows faces flat. */
  async shadeFlat(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "shadeFlat", ...parts });
  }

  /** Shows faces smooth. */
  async shadeSmooth(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "shadeSmooth", ...parts });
  }

  /** Moves points along their normals. */
  async shrinkFatten(parts: Parts, settings: ShrinkFattenSettings): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "shrinkFatten", ...parts, settings });
  }

  /** Evens out points. */
  async smooth(parts: Parts, settings: SmoothSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "smooth", ...parts, settings });
  }

  /** Moves points toward a sphere. */
  async sphere(parts: Parts, settings: SphereSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "sphere", ...parts, settings });
  }

  /** Sweeps faces around an axis. */
  async spin(parts: Parts, settings: SpinSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "spin", ...parts, settings });
  }

  /** Separates the faces along edges. */
  async split(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "split", ...parts });
  }

  /** Divides faces into smaller ones. */
  async subdivide(parts: Parts, settings: SubdivideSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "subdivide", ...parts, settings });
  }

  /** Moves part of a mesh, in scene space. */
  async translate(parts: Parts, settings: TranslateSettings): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "translate", ...parts, settings });
  }

  /** Splits faces into triangles. */
  async triangulate(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "triangulate", ...parts });
  }

  /** Projects texture coordinates onto faces. */
  async uvProject(parts: Parts, settings: UVProjectSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "uvProject", ...parts, settings });
  }

  /** Unwraps texture coordinates. */
  async uvUnwrap(settings: UVUnwrapSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "uvUnwrap", settings });
  }

  /** Merges points that are close together. */
  async weld(parts: Parts, settings: WeldSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "weld", ...parts, settings });
  }

  /** Cut the points off, or round them. */
  async bevelVertices(parts: Parts, settings: BevelVerticesSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "bevelVertices", ...parts, settings });
  }

  /** Tear the surface open along the edges, or at the points. */
  async rip(parts: Parts, settings: RipSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "rip", ...parts, settings });
  }

  /** Shrink each connected group of edges or faces to one point. */
  async collapse(parts: Parts): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "collapse", ...parts });
  }

  /** Remove edge loops and join the faces on both sides. */
  async deleteLoop(parts: Parts, settings: DeleteLoopSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "deleteLoop", ...parts, settings });
  }

  /** Remove edges and points where the surface is nearly flat. */
  async dissolveFlat(parts: Parts, settings: DissolveFlatSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "dissolveFlat", ...parts, settings });
  }

  /** Pair adjoining triangles into quads. */
  async trianglesToQuads(parts: Parts, settings: TrianglesToQuadsSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "trianglesToQuads", ...parts, settings });
  }

  /** Undo even subdivision to get a coarser mesh. */
  async reduceSubdivision(parts: Parts, settings: ReduceSubdivisionSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "reduceSubdivision", ...parts, settings });
  }

  /** Move the selection the same distance away from its center, or toward it. */
  async pushPull(parts: Parts, settings: PushPullSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "pushPull", ...parts, settings });
  }

  /** Slant the selection along one axis. */
  async shear(parts: Parts, settings: ShearSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "shear", ...parts, settings });
  }

  /** Add an edge loop on both sides of the edges. */
  async offsetEdgeLoops(parts: Parts, settings: OffsetEdgeLoopsSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "offsetEdgeLoops", ...parts, settings });
  }

  /** Turn the faces into a panel with thickness. */
  async solidifyFaces(parts: Parts, settings: SolidifyFacesSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "solidifyFaces", ...parts, settings });
  }

  /** Turn the faces into bars along their edges. */
  async wireframeFaces(parts: Parts, settings: WireframeFacesSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "wireframeFaces", ...parts, settings });
  }

  /** Cut the faces where they cross the rest of the mesh, or join the two. */
  async intersect(parts: Parts, settings: IntersectSettings = {}): Promise<void> {
    await this.object.scene.meshEdit({ id: this.object.id, operation: "intersect", ...parts, settings });
  }
}

/** A live change to an object's shape. */
export class Modifier {
  readonly id: string;
  readonly object: SceneObject;
  constructor(id: string, object: SceneObject) {
    this.id = id;
    this.object = object;
  }

  /** Changes its name. */
  async rename(name: string): Promise<void> {
    await this.object.scene.modifierSet({ id: this.object.id, modifierID: this.id, name });
  }

  /** Turns it on or off. */
  async enable(enabled: boolean): Promise<void> {
    await this.object.scene.modifierSet({ id: this.object.id, modifierID: this.id, enabled });
  }

  /** Moves it to another place in the list, from 0. */
  async move(index: number): Promise<void> {
    await this.object.scene.modifierMove({ id: this.object.id, modifierID: this.id, index });
  }

  /** Makes it, and those above it, part of the mesh. */
  async apply(): Promise<void> {
    await this.object.scene.modifierApply({ id: this.object.id, modifierID: this.id });
  }

  /** Removes it. */
  async remove(): Promise<void> {
    await this.object.scene.modifierRemove({ id: this.object.id, modifierID: this.id });
  }
}

/** A named surface. */
export class Material {
  readonly id: string;
  readonly scene: Scene;
  constructor(id: string, scene: Scene) {
    this.id = id;
    this.scene = scene;
  }

  /** Changes its name. */
  async rename(name: string): Promise<void> {
    await this.scene.materialSet({ materialID: this.id, name });
  }

  /** Changes settings. The ones that are left out stay as they are. */
  async change(settings: MaterialSettings): Promise<void> {
    await this.scene.materialSet({ materialID: this.id, settings });
  }

  /** Uses an image of the project as a texture. */
  async setTexture(channel: "baseColor" | "normal" | "occlusion" | "metallicRoughness" | "emissive", imageID: string, settings?: TextureSettings): Promise<void> {
    await this.scene.materialTexture({ materialID: this.id, channel, imageID, settings });
  }

  /** Removes a texture. */
  async clearTexture(channel: "baseColor" | "normal" | "occlusion" | "metallicRoughness" | "emissive"): Promise<void> {
    await this.scene.materialClearTexture({ materialID: this.id, channel });
  }

  /** Makes a copy of it. */
  async copy(): Promise<Material> {
    const made = new Material(newID(), this.scene);
    await this.scene.materialCopy({ materialID: this.id, newMaterialID: made.id });
    return made;
  }

  /** Deletes it. No object may use it. */
  async remove(): Promise<void> {
    await this.scene.materialRemove({ materialID: this.id });
  }
}

/** A named group of objects. */
export class Collection {
  readonly id: string;
  readonly scene: Scene;
  constructor(id: string, scene: Scene) {
    this.id = id;
    this.scene = scene;
  }

  /** Changes its name. */
  async rename(name: string): Promise<void> {
    await this.scene.collectionSet({ collectionID: this.id, name });
  }

  /** Shows or hides its objects in the view. */
  async show(visible: boolean): Promise<void> {
    await this.scene.collectionSet({ collectionID: this.id, visible });
  }

  /** Locks its objects so that they cannot be changed, or unlocks them. */
  async lock(locked: boolean): Promise<void> {
    await this.scene.collectionSet({ collectionID: this.id, locked });
  }

  /** Puts it inside another collection. */
  async setParent(parent: Collection): Promise<void> {
    await this.scene.collectionSet({ collectionID: this.id, parentCollectionID: parent.id });
  }
}
