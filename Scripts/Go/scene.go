package macpoly

import (
	"fmt"
	"strings"
)

const pageSize = 1024

// Place is a position, rotation and scale. Parts that are left out stay as they are.
type Place struct {
	Position *Vector
	Rotation *Quaternion
	// Degrees around x, y and z, in place of Rotation.
	Degrees *Vector
	Scale   *Vector
}

// Geometry is points and faces. Faces hold point numbers, from 0.
type Geometry struct {
	Points []Vector `json:"points"`
	Faces  [][]int  `json:"faces"`
}

func (g Geometry) pack() (positions Float64s, counts, indices Uint32s) {
	for _, point := range g.Points {
		positions = append(positions, point[:]...)
	}
	for _, face := range g.Faces {
		counts = append(counts, uint32(len(face)))
		for _, index := range face {
			indices = append(indices, uint32(index))
		}
	}
	return positions, counts, indices
}

func unpackGeometry(data MeshReadResult) Geometry {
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
	return Geometry{points, faces}
}

// Parts names the parts of a mesh an operation works on.
type Parts struct {
	vertices, edges, faces []int
	target, part           *string
}

var (
	// All is the whole mesh.
	All = Parts{target: Set("all")}
	// LastResult is what the previous operation on the mesh made.
	LastResult = Parts{target: Set("result")}
)

// Faces, Edges and Vertices name parts by number, from 0, in the order of Mesh.Read.
func Faces(numbers ...int) Parts    { return Parts{faces: numbers} }
func Edges(numbers ...int) Parts    { return Parts{edges: numbers} }
func Vertices(numbers ...int) Parts { return Parts{vertices: numbers} }

// Part names a part in words, such as "top rim" or "vertical edges". It is still right after the shape changed.
func Part(words string) Parts { return Parts{part: Set(words)} }

func (m Mesh) edit(parts Parts, operation string, settings any) error {
	_, err := m.object.scene.MeshEdit(MeshEditFields{ID: m.object.ID, Operation: operation, Vertices: parts.vertices, Edges: parts.edges,
		Faces: parts.faces, Target: parts.target, Part: parts.part, Settings: settings})
	return err
}

func (o Object) addModifier(kind string, settings any) (Modifier, error) {
	modifier := Modifier{NewID(), o}
	_, err := o.scene.ModifierAdd(ModifierAddFields{ID: o.ID, ModifierID: modifier.ID, Kind: kind, Settings: settings})
	return modifier, err
}

func named[T any](records []map[string]any, make func(id, name string) T) []T {
	var items []T
	for _, record := range records {
		id, _ := record["id"].(string)
		name, _ := record["name"].(string)
		items = append(items, make(id, name))
	}
	return items
}

func pages[T any](next func(offset int) (int, []map[string]any, error), make func(id, name string) T) ([]T, error) {
	var items []T
	for {
		total, records, err := next(len(items))
		if err != nil {
			return nil, err
		}
		items = append(items, named(records, make)...)
		if len(items) >= total || len(records) == 0 {
			return items, nil
		}
	}
}

// wrongCount says that no thing, or more than one, has the name.
func wrongCount[T any](kind, name string, found []T, id func(T) string) error {
	if len(found) == 0 {
		return fmt.Errorf("no %s are named %q", kind, name)
	}
	var ids []string
	for _, item := range found[:min(len(found), 8)] {
		ids = append(ids, id(item))
	}
	return fmt.Errorf("%d %s are named %q. Use the ID of the one you mean: %s", len(found), kind, name, strings.Join(ids, ", "))
}
