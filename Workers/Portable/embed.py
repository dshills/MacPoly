"""Generate a sealed PTX + regression data header from the build's trusted inputs."""
import hashlib
from pathlib import Path
import struct
import sys

fixtures = Path(__file__).resolve().parents[2] / "Fixtures" / "Distributed"


def checked(path, expected):
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != expected:
        raise ValueError(f"Wrong build input {path}")
    return data


def array(name, data):
    print(f"constexpr unsigned char {name}[] = {{")
    for start in range(0, len(data), 48):
        print(",".join(map(str, data[start:start+48])) + ",")
    print("};")


if len(sys.argv) == 3:
    sys.stdout = open(sys.argv[2], "w", encoding="ascii")
ptx = Path(sys.argv[1]).read_text(encoding="ascii")
if ')MACPOLY"' in ptx or "__raygen__trace" not in ptx:
    raise ValueError("Unexpected PTX")
print("namespace builtin {")
print('constexpr char program[] = R"MACPOLY(' + ptx + ')MACPOLY";')
dome = checked(fixtures / "Studio.f16", "6ffcdef0fa4d6383637973a9ce20952bae1ac24cf063eac087518dd1ccb2e206")
array("dome", struct.pack("<131072f", *struct.unpack("<131072e", dome)))
array("reference", checked(fixtures / "M1.rgba", "fa9fa6627fc15b8122fb636af811839cb5745ed5f4b61475628fb1d06e5d7116"))
chart = fixtures / "Chart"
array("manifest", checked(chart / "scene.json", "b606ace55bc3cf4a6c4b067346b7f0d4804320be75fe8aebeb5bdd17ecf92a88"))
blobs = sorted((chart / "blobs").glob("[0-9a-f]*"))
for i, path in enumerate(blobs):
    array("blob" + str(i), checked(path, path.name))
print("const std::map<std::string, portable::Bytes> blobs{")
for i, path in enumerate(blobs):
    print('{"%s",blob%d},' % (path.name, i))
print("};\n}")
