"""Use the bundled Blender Python interpreter, which supplies NumPy."""
import unittest

try:
    import numpy as np
except ModuleNotFoundError:
    np = None

import curved


def fixture():
    # An open 8x8 patch, asymmetric in Z. Two UV values for each seam vertex.
    i,j = np.meshgrid(np.arange(9),np.arange(9))
    points = np.column_stack([1+i.ravel()/4,(j.ravel()-4)/40,j.ravel()/4-1])
    faces = []
    uvs = []
    pairs = set()
    for row in range(8):
        for col in range(8):
            a = row*9 + col
            cycle = [a,a+9,a+10,a+1]
            faces.append([*cycle, row%2])
            uvs.append([(v%9/8+(0.25 if col>=4 else 0),v//9/8) for v in cycle])
            pairs.update(tuple(sorted(pair)) for pair in zip(cycle,cycle[1:]+cycle[:1]))
    edges = [[a,b,2 if a%9 == b%9 == 4 else 4 if a%9 == b%9 == 2 else 0] for a,b in sorted(pairs)]
    normal = np.array([0,1,-0.1])/np.sqrt(1.01)
    return dict(xyz=points,edges=np.array(edges),faces=np.array(faces),uv=np.array(uvs),
                normals=np.tile(normal,(len(faces),1)))


def verify(case):
    return curved.compare(curved.canonical(case,4,"subdivide",True),
                          curved.canonical(fixture(),4,"subdivide",True))


@unittest.skipIf(np is None, "Use Blender's bundled Python for the W01 NumPy tests")
class CurvedTests(unittest.TestCase):
    def test_reindex(self):
        case = fixture()
        case["xyz"] = case["xyz"][::-1]
        case["faces"][:,:4] = 80 - np.roll(case["faces"][:,:4],1,axis=1)
        case["uv"] = np.roll(case["uv"],1,axis=1)
        case["edges"][:,:2] = 80 - case["edges"][:,1::-1]
        self.assertEqual(verify(case)["seams"],8)

    def test_reverse_winding(self):
        case = fixture()
        case["faces"][0,:4] = case["faces"][0,3::-1]
        case["uv"][0] = case["uv"][0,::-1]
        self.assertRaisesRegex(ValueError,"winding",verify,case)

    def test_wrong_seam(self):
        case = fixture()
        a,b = case["edges"][:,2]==2, case["edges"][:,2]==4
        case["edges"][a,2],case["edges"][b,2] = 4,2
        self.assertRaisesRegex(ValueError,"Seam",verify,case)

    def test_missing_crease(self):
        case = fixture()
        case["edges"][case["edges"][:,2]==4,2] = 0
        self.assertRaisesRegex(ValueError,"crease",verify,case)

    def test_collapsed_atlas(self):
        case = fixture()
        case["uv"][:,:,0][case["uv"][:,:,0]==0.75] = 0.5
        self.assertRaisesRegex(ValueError,"split",verify,case)

    def test_uv_drift(self):
        case = fixture()
        case["uv"][0,1,1] += 0.01
        self.assertRaisesRegex(ValueError,"UV",verify,case)

    def test_stale_slot(self):
        case = fixture()
        case["faces"][1,4] = 3
        self.assertRaisesRegex(ValueError,"material",verify,case)

    def test_shift(self):
        case = fixture()
        case["xyz"][0,1] += 0.00002
        self.assertRaisesRegex(ValueError,"position",verify,case)

    def test_flipped_normal(self):
        case = fixture()
        case["normals"][5] *= -1
        self.assertRaisesRegex(ValueError,"normal",verify,case)

    def test_overlapping_islands(self):
        case = fixture()
        xyz,edges = case["xyz"],case["edges"]
        # A reflected copy covers exactly the same projected lattice.
        p,q = curved.labels(np.vstack([xyz,xyz*[1,1,-1]]),np.vstack([edges,edges+[81,81,0]]))
        self.assertEqual(q,2)
        self.assertEqual(set(p),{4,5})


if __name__ == "__main__":
    unittest.main()
