// Package macpoly lets a Go program change a MacPoly project.
//
//	func main() {
//		macpoly.Main("Add a post", func(s *macpoly.Scene) error {
//			post, err := s.Add("Post", "cube")
//			if err != nil {
//				return err
//			}
//			return post.Mesh().Bevel(macpoly.All, macpoly.BevelSettings{Width: 0.02})
//		}, macpoly.EditDocument, macpoly.EditMesh)
//	}
//
// Everything happens on a copy. It becomes one undo step when the function
// returns nil. Run the program in MacPoly or with "macpoly script run".
package macpoly

import (
	"bufio"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"net"
	"os"
)

type (
	// Permission is something a script may do. Ask only for what it needs.
	Permission string
	// Vector is x, y, z. Y is up and lengths are in meters.
	Vector [3]float64
	// Quaternion is x, y, z, w.
	Quaternion [4]float64
	// Color is red, green, blue and opacity, from 0 to 1.
	Color [4]float64
)

// Error is a refused command.
type Error struct {
	// Code is a stable name, such as "invalid_command".
	Code    string
	Message string
	// Command is its place in the batch, or -1.
	Command int
}

func (e *Error) Error() string { return e.Message }

// Set fills in an optional setting: macpoly.BevelModifier{Width: macpoly.Set(0.02)}.
func Set[T any](value T) *T { return &value }

// NewID makes an ID for something a script is about to create.
func NewID() string {
	var b [16]byte
	rand.Read(b[:])
	b[6], b[8] = b[6]&0x0f|0x40, b[8]&0x3f|0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", b[:4], b[4:6], b[6:8], b[8:10], b[10:])
}

// Buffers travel as base64 of little-endian numbers.
type (
	Float64s []float64
	Float32s []float32
	Uint32s  []uint32
)

func pack[T any](values []T, size int, put func([]byte, T)) ([]byte, error) {
	raw := make([]byte, len(values)*size)
	for i, value := range values {
		put(raw[i*size:], value)
	}
	return json.Marshal(base64.StdEncoding.EncodeToString(raw))
}

func unpack[T any](data []byte, size int, get func([]byte) T) ([]T, error) {
	var raw []byte
	if err := json.Unmarshal(data, &raw); err != nil {
		return nil, err
	}
	if len(raw)%size != 0 {
		return nil, errors.New("macpoly: incomplete buffer")
	}
	values := make([]T, len(raw)/size)
	for i := range values {
		values[i] = get(raw[i*size:])
	}
	return values, nil
}

func (v Float64s) MarshalJSON() ([]byte, error) {
	return pack(v, 8, func(b []byte, x float64) { binary.LittleEndian.PutUint64(b, math.Float64bits(x)) })
}

func (v *Float64s) UnmarshalJSON(data []byte) (err error) {
	*v, err = unpack(data, 8, func(b []byte) float64 { return math.Float64frombits(binary.LittleEndian.Uint64(b)) })
	return err
}

func (v Float32s) MarshalJSON() ([]byte, error) {
	return pack(v, 4, func(b []byte, x float32) { binary.LittleEndian.PutUint32(b, math.Float32bits(x)) })
}

func (v *Float32s) UnmarshalJSON(data []byte) (err error) {
	*v, err = unpack(data, 4, func(b []byte) float32 { return math.Float32frombits(binary.LittleEndian.Uint32(b)) })
	return err
}

func (v Uint32s) MarshalJSON() ([]byte, error) {
	return pack(v, 4, func(b []byte, x uint32) { binary.LittleEndian.PutUint32(b, x) })
}

func (v *Uint32s) UnmarshalJSON(data []byte) (err error) {
	*v, err = unpack(data, 4, binary.LittleEndian.Uint32)
	return err
}

// Scene is the project's scene, on a copy that belongs to this script.
type Scene struct {
	// ProjectID and Revision name the project the copy was made from.
	ProjectID string
	Revision  uint64

	connection net.Conn
	reader     *bufio.Reader
	count      int
}

func (s *Scene) call(method string, params, result any) error {
	s.count++
	message, err := json.Marshal(map[string]any{"jsonrpc": "2.0", "id": s.count, "method": method, "params": params})
	if err != nil {
		return err
	}
	if _, err := s.connection.Write(append(message, '\n')); err != nil {
		return err
	}
	line, err := s.reader.ReadBytes('\n')
	if err != nil {
		return fmt.Errorf("MacPoly closed the connection: %w", err)
	}
	var reply struct {
		Result json.RawMessage
		Error  *struct {
			Message string
			Data    struct {
				Code    string
				Command *int
			}
		}
	}
	if err := json.Unmarshal(line, &reply); err != nil {
		return err
	}
	if reply.Error != nil {
		refused := &Error{Code: reply.Error.Data.Code, Message: reply.Error.Message, Command: -1}
		if reply.Error.Data.Command != nil {
			refused.Command = *reply.Error.Data.Command
		}
		return refused
	}
	if result == nil {
		return nil
	}
	return json.Unmarshal(reply.Result, result)
}

// Command runs one command by name. The generated methods call it.
func (s *Scene) Command(name string, fields, result any) error {
	results, err := s.Batch(Step{name, fields})
	if err != nil || result == nil {
		return err
	}
	return json.Unmarshal(results[0], result)
}

// Step is one command of a batch.
type Step struct {
	Name   string
	Fields any
}

// Batch runs up to 512 commands that succeed or fail together.
func (s *Scene) Batch(steps ...Step) ([]json.RawMessage, error) {
	commands := make([]map[string]json.RawMessage, len(steps))
	for i, step := range steps {
		data, err := json.Marshal(step.Fields)
		if endless := new(json.UnsupportedValueError); errors.As(err, &endless) {
			return nil, &Error{Code: "invalid_command", Message: "Numbers must be finite.", Command: i}
		}
		if err != nil {
			return nil, err
		}
		if err := json.Unmarshal(data, &commands[i]); err != nil {
			return nil, err
		}
		if commands[i] == nil {
			commands[i] = map[string]json.RawMessage{}
		}
		commands[i]["op"], _ = json.Marshal(step.Name)
	}
	var reply struct{ Results []json.RawMessage }
	if err := s.call("session.run", map[string]any{"commands": commands}, &reply); err != nil {
		return nil, err
	}
	if len(reply.Results) != len(steps) {
		return nil, errors.New("macpoly: incomplete reply")
	}
	return reply.Results, nil
}

// Null clears a tool's setting that can be empty. Nil leaves it as it is.
var Null = json.RawMessage("null")

// Picture is an image a tool made.
type Picture struct {
	// Type is its kind, such as "image/png".
	Type string
	Data []byte
}

// ToolReply is what a tool answers.
type ToolReply struct {
	// Result is the tool's own JSON. Read puts it in a value of yours.
	Result   json.RawMessage
	Notes    []string
	Pictures []Picture
	// Selection holds the IDs of the selected objects.
	Selection []string
}

// Read puts the result in a struct or map.
func (r *ToolReply) Read(value any) error { return json.Unmarshal(r.Result, value) }

// Tools gives every tool that agents have, by name.
func (s *Scene) Tools() Tools { return Tools{s} }

// Tool runs one tool by its own name and waits until it is done. The methods
// of Tools call it.
func (s *Scene) Tool(name string, settings any) (*ToolReply, error) {
	if settings == nil {
		settings = struct{}{}
	}
	reply := new(ToolReply)
	err := s.call("session.tool", map[string]any{"tool": name, "settings": settings}, reply)
	if endless := new(json.UnsupportedValueError); errors.As(err, &endless) {
		err = &Error{Code: "invalid_command", Message: "Numbers must be finite.", Command: -1}
	}
	if err != nil {
		return nil, err
	}
	return reply, nil
}

// Run opens the project MacPoly started this program for and calls work. The
// label names the undo step. Without needs, MacPoly works out from the script
// what it needs.
func Run(label string, work func(*Scene) error, needs ...Permission) error {
	path, token := os.Getenv("MACPOLY_SOCKET"), os.Getenv("MACPOLY_TOKEN")
	if path == "" || token == "" {
		return errors.New("run this script in MacPoly, or with: macpoly script run <script> --project <project> --preview")
	}
	connection, err := net.Dial("unix", path)
	if err != nil {
		return err
	}
	// Without session.finish, MacPoly drops the copy.
	defer connection.Close()
	scene := &Scene{connection: connection, reader: bufio.NewReader(connection)}
	asked := map[string]any{"token": token, "protocol": protocol, "client": "go"}
	if len(needs) > 0 {
		asked["permissions"] = needs
	}
	var opened struct {
		Project struct {
			ID       string
			Revision uint64
		}
	}
	if err := scene.call("session.open", asked, &opened); err != nil {
		return err
	}
	scene.ProjectID, scene.Revision = opened.Project.ID, opened.Project.Revision
	if err := work(scene); err != nil {
		return err
	}
	return scene.call("session.finish", map[string]any{"label": label}, nil)
}

// Main is Run for a whole program. It prints an error and exits with status 1.
func Main(label string, work func(*Scene) error, needs ...Permission) {
	if err := Run(label, work, needs...); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
