package main

import (
	"fmt"

	"macpoly.com/scripting"
)

func main() {
	macpoly.Main("Light and sculpt", func(s *macpoly.Scene) error {
		ball, err := s.Add("Clay ball", "sphere")
		if err != nil {
			return err
		}
		tools := s.Tools()
		light, err := tools.ObjectAddLight(macpoly.ObjectAddLightTool{
			Kind: macpoly.Set("area"), Name: macpoly.Set("Window"), Position: &macpoly.Vector{2, 3, 2}, Width: macpoly.Set(2.0),
		})
		if err != nil {
			return err
		}
		if _, err := tools.MeshSculptStroke(macpoly.MeshSculptStrokeTool{
			Object: ball.ID, Brush: "draw", Points: []macpoly.Vector{{0, 0, 0.5}, {0.15, 0, 0.45}}, Radius: macpoly.Set(0.2), Strength: macpoly.Set(0.8),
		}); err != nil {
			return err
		}
		if _, err := tools.ObjectPhysics(macpoly.ObjectPhysicsTool{
			Action: "apply", Objects: []string{ball.ID}, Kind: macpoly.Set("rigid"), Mass: macpoly.Set(2.0),
		}); err != nil {
			return err
		}
		fmt.Println("light", len(light.Selection), "selected")
		return nil
	}, macpoly.EditDocument, macpoly.RunTools)
}
