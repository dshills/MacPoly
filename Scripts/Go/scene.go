package macpoly

import "fmt"

// Object is an object in the scene.
type Object struct {
	ID    string
	scene *Scene
}

// Material is a named surface.
type Material struct {
	ID    string
	scene *Scene
}

// Modifier is a live change to an object's shape.
type Modifier struct {
	ID     string
	object Object
}

// MeshOperation is Extrude, Bevel, Inset or another operation for Edit.
type MeshOperation interface{ operation() string }

// ModifierKind is BevelModifier, MirrorModifier or another kind for AddModifier.
type ModifierKind interface{ modifier() string }

// Parts names the parts of a mesh an operation works on.
type Parts struct {
	vertices, edges, faces []int
	target                 string
}

var (
	// All is the whole mesh.
	All = Parts{target: "all"}
	// LastResult is what the previous operation on the object made.
	LastResult = Parts{target: "result"}
)

// Faces, Edges and Vertices name parts by number, from 0, in the order of ReadMesh.
func Faces(numbers ...int) Parts    { return Parts{faces: numbers} }
func Edges(numbers ...int) Parts    { return Parts{edges: numbers} }
func Vertices(numbers ...int) Parts { return Parts{vertices: numbers} }

// Add adds a cube, plane, sphere, cylinder, cone or torus.
func (s *Scene) Add(name, shape string) (Object, error) {
	object := Object{NewID(), s}
	_, err := s.ObjectAdd(ObjectAddFields{ID: object.ID, MeshID: NewID(), Name: name, Primitive: shape})
	return object, err
}

// AddMesh adds an object from points and faces. Faces hold point numbers, from 0.
func (s *Scene) AddMesh(name string, points []Vector, faces [][]int) (Object, error) {
	object := Object{NewID(), s}
	positions, counts, indices := geometry(points, faces)
	_, err := s.MeshAdd(MeshAddFields{ID: object.ID, MeshID: NewID(), Name: name, Positions: positions, Counts: counts, Indices: indices})
	return object, err
}

func geometry(points []Vector, faces [][]int) (positions Float64s, counts, indices Uint32s) {
	for _, point := range points {
		positions = append(positions, point[:]...)
	}
	for _, face := range faces {
		counts = append(counts, uint32(len(face)))
		for _, index := range face {
			indices = append(indices, uint32(index))
		}
	}
	return positions, counts, indices
}

// AddMaterial adds a material.
func (s *Scene) AddMaterial(name string, settings MaterialSettings) (Material, error) {
	material := Material{NewID(), s}
	_, err := s.MaterialAdd(MaterialAddFields{MaterialID: material.ID, Name: name, Settings: settings})
	return material, err
}

// Named is an object with its name.
type Named struct {
	Object
	Name string
}

// Objects lists every object.
func (s *Scene) Objects() ([]Named, error) {
	var found []Named
	for {
		page, err := s.ObjectsList(ObjectsListFields{Offset: Set(len(found)), Count: Set(1024)})
		if err != nil {
			return nil, err
		}
		for _, item := range page.Objects {
			id, _ := item["id"].(string)
			name, _ := item["name"].(string)
			found = append(found, Named{Object{id, s}, name})
		}
		if len(found) >= page.Total || len(page.Objects) == 0 {
			return found, nil
		}
	}
}

// Find returns the one object with this name.
func (s *Scene) Find(name string) (Object, error) {
	objects, err := s.Objects()
	if err != nil {
		return Object{}, err
	}
	var match []Object
	for _, object := range objects {
		if object.Name == name {
			match = append(match, object.Object)
		}
	}
	if len(match) != 1 {
		return Object{}, fmt.Errorf("%d objects are named %q", len(match), name)
	}
	return match[0], nil
}

// Select selects objects. The last one becomes active.
func (s *Scene) Select(objects ...Object) error {
	ids := make([]string, len(objects))
	for i, object := range objects {
		ids[i] = object.ID
	}
	_, err := s.SelectionSet(SelectionSetFields{IDs: ids})
	return err
}

// Read returns the name, position, rotation, scale and parent.
func (o Object) Read() (ObjectGetResult, error) { return o.scene.ObjectGet(ObjectGetFields{ID: o.ID}) }

// Place is a position, rotation and scale. Parts that are left out stay as they are.
type Place struct {
	Position *Vector
	Rotation *Quaternion
	Scale    *Vector
}

// Move puts an object in a place.
func (o Object) Move(place Place) error {
	return o.scene.ObjectTransform(ObjectTransformFields{ID: o.ID, Translation: place.Position, Rotation: place.Rotation, Scale: place.Scale})
}

// Rename changes the name.
func (o Object) Rename(name string) error {
	return o.scene.ObjectRename(ObjectRenameFields{ID: o.ID, Name: name})
}

// Remove deletes the object and keeps its children.
func (o Object) Remove() error { return o.scene.ObjectRemove(ObjectRemoveFields{IDs: []string{o.ID}}) }

// SetParent puts the object under a parent without moving it.
func (o Object) SetParent(parent Object) error {
	return o.scene.ObjectParent(ObjectParentFields{ID: o.ID, ParentID: &parent.ID})
}

// SetMaterial puts a material in the first slot.
func (o Object) SetMaterial(material Material) error {
	return o.scene.MaterialAssign(MaterialAssignFields{ID: o.ID, MaterialID: material.ID})
}

// ReadMesh returns the points, and the faces as point numbers.
func (o Object) ReadMesh() ([]Vector, [][]int, error) {
	data, err := o.scene.MeshRead(MeshReadFields{ID: o.ID})
	if err != nil {
		return nil, nil, err
	}
	points := make([]Vector, len(data.Positions)/3)
	for i := range points {
		points[i] = Vector(data.Positions[i*3 : i*3+3])
	}
	faces, start := make([][]int, len(data.Counts)), 0
	for i, count := range data.Counts {
		for _, index := range data.Indices[start : start+int(count)] {
			faces[i] = append(faces[i], int(index))
		}
		start += int(count)
	}
	return points, faces, nil
}

// Edit runs one mesh operation: seat.Edit(macpoly.Faces(0), macpoly.Extrude{Distance: 0.1}).
func (o Object) Edit(parts Parts, operation MeshOperation) error {
	fields := MeshEditFields{ID: o.ID, Operation: operation.operation(), Vertices: parts.vertices, Edges: parts.edges, Faces: parts.faces, Settings: operation}
	if parts.target != "" {
		fields.Target = &parts.target
	}
	_, err := o.scene.MeshEdit(fields)
	return err
}

// AddModifier adds a modifier after the others.
func (o Object) AddModifier(kind ModifierKind) (Modifier, error) {
	modifier := Modifier{NewID(), o}
	_, err := o.scene.ModifierAdd(ModifierAddFields{ID: o.ID, ModifierID: modifier.ID, Kind: kind.modifier(), Settings: kind})
	return modifier, err
}

// Apply makes the modifier, and those above it, part of the mesh.
func (m Modifier) Apply() error {
	_, err := m.object.scene.ModifierApply(ModifierApplyFields{ID: m.object.ID, ModifierID: m.ID})
	return err
}

// Set changes a material. Settings that are left out stay as they are.
func (m Material) Set(settings MaterialSettings) error {
	return m.scene.MaterialSet(MaterialSetFields{MaterialID: m.ID, Settings: settings})
}
