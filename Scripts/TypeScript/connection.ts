import { randomUUID } from "node:crypto";
import { createConnection, type Socket } from "node:net";
import { createInterface } from "node:readline";
import type { ErrorCode } from "./commands.ts";
import { Tools } from "./tools.ts";

/** x, y, z. Y is up and lengths are in meters. */
export type Vector = readonly [number, number, number];
/** x, y, z, w */
export type Quaternion = readonly [number, number, number, number];
/** Red, green, blue and opacity, from 0 to 1. The opacity can be left out. */
export type Color = readonly [number, number, number] | readonly [number, number, number, number];
export type Json = Record<string, unknown>;

/** A position, rotation and scale. Parts that are left out stay as they are. */
export interface Place {
  position?: Vector;
  /** Degrees around x, y and z, or a quaternion. */
  rotation?: Vector | Quaternion;
  /** Degrees around x, y and z, in place of rotation. */
  degrees?: Vector;
  scale?: Vector;
}

/** Points and faces. Faces hold point numbers, from 0. */
export interface Geometry {
  points: readonly Vector[];
  faces: readonly (readonly number[])[];
}

/** The parts of a mesh an operation works on. */
export interface Parts {
  readonly vertices?: readonly number[];
  readonly edges?: readonly number[];
  readonly faces?: readonly number[];
  readonly target?: "all" | "result";
  readonly part?: string;
}

/** The whole mesh. */
export const all: Parts = { target: "all" };
/** What the previous operation on the mesh made. */
export const lastResult: Parts = { target: "result" };
/** Parts by number, from 0, in the order of mesh.read. */
export const faces = (...numbers: number[]): Parts => ({ faces: numbers });
export const edges = (...numbers: number[]): Parts => ({ edges: numbers });
export const vertices = (...numbers: number[]): Parts => ({ vertices: numbers });
/** A part in words, such as "top rim" or "vertical edges". Still right after the shape changed. */
export const part = (words: string): Parts => ({ part: words });

/** A refused command. */
export class ScriptError extends Error {
  readonly code: ErrorCode;
  /** The place of the refused command in its batch. */
  readonly command: number | undefined;
  constructor(code: ErrorCode, message: string, command?: number) {
    super(message);
    this.name = "ScriptError";
    this.code = code;
    this.command = command;
  }
}

/** Makes an ID for something a script is about to create. */
export const newID = (): string => randomUUID();

/** Numbers travel as base64. Macs are little-endian, so memory already has the right order. */
function encode(_: string, value: unknown): unknown {
  if (ArrayBuffer.isView(value)) return Buffer.from(value.buffer, value.byteOffset, value.byteLength).toString("base64");
  if (typeof value === "number" && !Number.isFinite(value)) throw new ScriptError("invalid_command", "Numbers must be finite.");
  // Lets a tool take an object or a material where it wants a name or an ID.
  if (value !== null && typeof value === "object" && "scene" in value && "id" in value) return value.id;
  return value;
}

const arrays = { f64: Float64Array, f32: Float32Array, u32: Uint32Array };

export function decode(text: unknown, kind: keyof typeof arrays): Float64Array | Float32Array | Uint32Array | undefined {
  if (typeof text !== "string") return undefined;
  const raw = Buffer.from(text, "base64");
  // A copy, because arrays of numbers need an aligned start.
  return new arrays[kind](new Uint8Array(raw).buffer);
}

export function pack({ points, faces }: Geometry) {
  return { positions: new Float64Array(points.flat()), counts: new Uint32Array(faces.map((face) => face.length)), indices: new Uint32Array(faces.flat()) };
}

export function unpack(data: { positions: Float64Array; counts: Uint32Array; indices: Uint32Array }): Geometry {
  const points: Vector[] = [];
  for (let i = 0; i < data.positions.length; i += 3) points.push([data.positions[i]!, data.positions[i + 1]!, data.positions[i + 2]!]);
  let start = 0;
  return { points, faces: Array.from(data.counts, (count) => Array.from(data.indices.subarray(start, (start += count)))) };
}

/** One message at a time over the private socket. */
export class Connection {
  private readonly socket: Socket;
  private readonly lines: AsyncIterator<string>;
  private count = 0;
  private last: Promise<unknown> = Promise.resolve();

  constructor(path: string) {
    this.socket = createConnection(path);
    // A lost connection shows as the end of the lines.
    this.socket.on("error", () => {});
    this.lines = createInterface({ input: this.socket, crlfDelay: Infinity })[Symbol.asyncIterator]();
  }

  /** Calls that are not awaited still run in order. */
  call(method: string, params: Json): Promise<Json> {
    const caller = new Error();
    const next = this.last.then(() => this.send(method, params)).catch((error) => {
      // Shows the line of the script that called, not this file.
      const frames = (caller.stack ?? "").split("\n").slice(1);
      const library = frames[0]?.match(/file:.*\//)?.[0] ?? "(none)";
      const lines = frames.filter((frame) => !frame.includes(library));
      if (error instanceof ScriptError && lines.length > 0) error.stack = `${error.name}: ${error.message}\n${lines.join("\n")}`;
      throw error;
    });
    this.last = next.catch(() => {});
    return next;
  }

  private async send(method: string, params: Json): Promise<Json> {
    const message = JSON.stringify({ jsonrpc: "2.0", id: ++this.count, method, params }, encode);
    this.socket.write(message + "\n");
    const line = await this.lines.next().catch(() => ({ done: true, value: undefined }));
    if (line.done || line.value === undefined) throw new ScriptError("cancelled", "MacPoly closed the connection.");
    const reply = JSON.parse(line.value);
    if (reply.error) throw new ScriptError(reply.error.data?.code ?? "invalid_request", reply.error.message, reply.error.data?.command);
    return reply.result;
  }

  /** Waits for calls the script did not await. A refused one is reported by its own promise. */
  async settle(): Promise<void> {
    await this.last;
  }

  close(): void {
    this.socket.destroy();
  }
}

export interface Step {
  op: string;
  [field: string]: unknown;
}

const pageSize = 1024;

/** What a tool answers. */
export interface ToolReply {
  /** The tool's own result. Its parts differ from tool to tool. */
  readonly result: any;
  readonly notes: readonly string[];
  /** The type is a kind such as "image/png". */
  readonly pictures: readonly { readonly type: string; readonly data: Buffer }[];
  /** The IDs of the selected objects. */
  readonly selection: readonly string[];
}

/** What every command goes through. */
export class Session {
  private readonly connection: Connection;
  constructor(connection: Connection) {
    this.connection = connection;
  }

  /** Runs one command by name. The methods for each command call it. */
  async command(op: string, fields: object = {}): Promise<Json> {
    // The reply repeats the name of the command, which is not part of its result.
    const { op: _, ...result } = (await this.batch([{ ...fields, op }]))[0]!;
    return result;
  }

  /** Runs up to 512 commands that succeed or fail together. */
  async batch(commands: readonly Step[]): Promise<Json[]> {
    const { results } = await this.connection.call("session.run", { commands });
    if (!Array.isArray(results) || results.length !== commands.length) throw new ScriptError("invalid_request", "MacPoly sent an incomplete reply.");
    return results;
  }

  /** Every tool that agents have, by name. */
  get tools(): Tools {
    return new Tools(this);
  }

  /** Runs one tool by its own name and waits until it is done. The methods of `tools` call it. */
  async tool(name: string, settings: object = {}): Promise<ToolReply> {
    const { result, notes, pictures, selection } = (await this.connection.call("session.tool", { tool: name, settings })) as any;
    return { result, notes, selection, pictures: pictures.map((picture: any) => ({ type: picture.type, data: Buffer.from(picture.data, "base64") })) };
  }
}

export function named<T extends object>(records: readonly Json[], make: (id: string) => T): (T & { readonly name: string })[] {
  return records.map((record) => Object.assign(make(String(record.id)), { name: String(record.name) }));
}

export async function pages(next: (page: { offset: number; count: number }) => Promise<{ total: number; records: Json[] }>): Promise<Json[]> {
  const items: Json[] = [];
  for (;;) {
    const { total, records } = await next({ offset: items.length, count: pageSize });
    items.push(...records);
    if (items.length >= total || records.length === 0) return items;
  }
}

export function only(records: readonly Json[], kind: string, name: string): string {
  const found = records.filter((record) => record.name === name);
  if (found.length !== 1) {
    const hint = found.length > 1 ? ` Use the ID of the one you mean: ${found.slice(0, 8).map((record) => record.id).join(", ")}` : "";
    throw new Error(`${found.length || "No"} ${kind}s are named "${name}".${hint}`);
  }
  return String(found[0]!.id);
}
