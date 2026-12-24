// Builds a stool. Give a number of legs to get something other than three.
package main

import (
	"fmt"
	"math"
	"os"
	"strconv"

	macpoly "macpoly.com/scripting"
)

const front = 2.0 // meters from the middle of the scene, toward you

func main() {
	legs := 3
	if len(os.Args) > 1 {
		legs, _ = strconv.Atoi(os.Args[1])
	}
	macpoly.Main("Make a stool", func(scene *macpoly.Scene) error { return stool(scene, legs) },
		macpoly.EditDocument, macpoly.ReadMesh, macpoly.EditMesh, macpoly.EditMaterial, macpoly.EditModifier)
}

func stool(scene *macpoly.Scene, legs int) error {
	oak, err := scene.AddMaterial("Oak", macpoly.MaterialSettings{
		BaseColor: &macpoly.Color{0.62, 0.42, 0.24, 1}, Roughness: macpoly.Set(0.55), SurfacePattern: macpoly.Set("woodGrain")})
	if err != nil {
		return err
	}
	seat, err := scene.AddSized("Seat", "cylinder", macpoly.Vector{0.36, 0.04, 0.36})
	if err != nil {
		return err
	}
	if err := seat.Place(macpoly.Place{Position: &macpoly.Vector{0, 0.46, front}}); err != nil {
		return err
	}
	shape, err := seat.Mesh().Read()
	if err != nil {
		return err
	}
	if err := seat.Mesh().Inset(macpoly.Faces(highest(shape)), macpoly.InsetSettings{Thickness: 0.027}); err != nil {
		return err
	}
	if err := seat.Mesh().Extrude(macpoly.LastResult, macpoly.ExtrudeSettings{Distance: -0.008}); err != nil {
		return err
	}
	if _, err := seat.AddBevel(macpoly.BevelModifier{Width: macpoly.Set(0.004), Segments: macpoly.Set(3)}); err != nil {
		return err
	}
	if err := seat.SetMaterial(oak); err != nil {
		return err
	}

	parts := []macpoly.Object{seat}
	for number := range legs {
		turn := 2 * math.Pi * float64(number) / float64(legs)
		x, z := math.Cos(turn), math.Sin(turn)
		lean := 8 * math.Pi / 180
		leg, err := scene.AddSized(fmt.Sprintf("Leg %d", number+1), "cylinder", macpoly.Vector{0.028, 0.45, 0.028})
		if err != nil {
			return err
		}
		if err := leg.Place(macpoly.Place{
			Position: &macpoly.Vector{0.14 * x, 0.22, front + 0.14*z}, Scale: &macpoly.Vector{0.014, 0.225, 0.014},
			Rotation: &macpoly.Quaternion{z * math.Sin(lean/2), 0, -x * math.Sin(lean/2), math.Cos(lean / 2)}}); err != nil {
			return err
		}
		if err := leg.SetMaterial(oak); err != nil {
			return err
		}
		parts = append(parts, leg)
	}
	if err := scene.Select(parts...); err != nil {
		return err
	}
	fmt.Printf("Made a stool with %d legs\n", legs)
	return nil
}

func highest(shape macpoly.Geometry) int {
	best, height := 0, math.Inf(-1)
	for i, face := range shape.Faces {
		sum := 0.0
		for _, point := range face {
			sum += shape.Points[point][1]
		}
		if mean := sum / float64(len(face)); mean > height {
			best, height = i, mean
		}
	}
	return best
}
