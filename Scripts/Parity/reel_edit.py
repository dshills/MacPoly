"""Move the film advance pointer and adjust the reel winding through a native transaction."""
import math
from pathlib import Path
import sys
from uuid import UUID

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Python"))
from macpoly import Client, Transaction


def edit(binary, folder):
    client = Client(binary)
    package = folder / "Camera.macpoly"
    listing = client.run(package, Transaction().call("objects.list"))
    parts = {item["name"]: UUID(item["id"]) for item in listing.results[0]["objects"]}
    angle = math.radians(-53)
    tx = Transaction("Thread projector", document_id=listing.document_id, revision=listing.revision)
    tx.transform(parts["Pointer"], translation=(0.452-0.146*math.sin(angle),1.08+0.146*math.cos(angle),0.662),
                 rotation=(0,0,math.sin(angle/2),math.cos(angle/2)))
    tx.transform(parts["ReturnFilm"], scale=(1.28,1.28,1))
    tx.transform(parts["SupplyFilm"], scale=(0.82,0.82,1))
    tx.select([parts[name] for name in ("SupplyFilm","ReturnFilm","Pointer")])
    (folder / "thread.json").write_bytes(tx.payload())
    preview = client.run(package, tx, preview=True)
    applied = client.run(package, tx, output=folder / "Threaded.macpoly")
    if preview.semantic_hash != applied.semantic_hash:
        raise ValueError("Applied change disagrees with preview")
    print(len(parts), "parts", applied.semantic_hash)


if __name__ == "__main__":
    edit(*(Path(s).resolve() for s in sys.argv[1:]))
