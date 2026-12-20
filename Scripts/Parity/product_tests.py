"""Faults known to make an apparently correct turntable a bad delivery."""
import unittest

import product


def specimen():
    return dict(
        hashes=["A","B","C","B","C","C"], widthMeters=[0.272,0.304,0.272,0.304,0.304],
        revisions=[0,1,2,1,2,0], sources=43, partCount=135, refitCount=16,
        images=dict(Sisal="s",Dials="d",Identification="i"))


def plate(x,y,z,width,height,material,sha):
    points = [[(x+width*(u-0.5))/1000,(y+height*(v-0.5))/1000,z/1000,u,v]
              for u,v in ((0,0),(0,1),(1,1),(1,0))]
    return dict(corners=points,material=material,sha256=sha)


def reading():
    return dict(meshes=135,fps=24, samples=[
        dict(time=t, **{k:product.rotate(t,p) for k,p in product.landmarks(304).items()}) for t in product.TIME],
        bounds={str(t): ([[-0.152,0.152],[0.012,0.184],[-0.044,0.044]] if t%48 == 0
                         else [[-0.044,0.044],[0.012,0.184],[-0.152,0.152]]) for t in range(0,97,24)},
        textures=dict(SisalCloth=plate(-48,98,51.65,168,132,"Basket","s"),
                      ScaleGlass=plate(88,131,54.3,84,42,"Scale","d"),
                      IDPlate=plate(0,61,-49,-72,36,"Plate","i")))


class ProductTests(unittest.TestCase):
    def setUp(self):
        self.native = specimen()
        self.data = reading()

    def verify(self):
        product.native_checks(self.native)
        product.measure(self.data,304,self.native)

    def test_full_orbit(self):
        self.verify()
        self.assertAlmostEqual(product.rotate(24,(-108,156,-52))[0],-0.052)
        self.assertAlmostEqual(product.rotate(24,(-108,156,-52))[2],0.108)

    def test_wrong_redo_hash(self):
        self.native["hashes"][4] = "B"
        self.assertRaises(ValueError,self.verify)

    def test_original_width_after_reopen(self):
        self.native["widthMeters"][4] = 0.272
        self.assertRaises(ValueError,self.verify)

    def test_cached_export(self):
        self.data["bounds"]["0"][0] = [-0.136,0.136]
        self.assertRaises(ValueError,self.verify)

    def test_flipped_label(self):
        for loop in self.data["textures"]["IDPlate"]["corners"]:
            loop[4] = 1-loop[4]
        self.assertRaises(ValueError,self.verify)

    def test_wrong_image(self):
        self.data["textures"]["ScaleGlass"]["sha256"] = "i"
        self.assertRaises(ValueError,self.verify)

    def test_stationary_knob(self):
        self.data["samples"][49]["TuningKnob"] = self.data["samples"][0]["TuningKnob"]
        self.assertRaises(ValueError,self.verify)

    def test_missing_subframe(self):
        del self.data["samples"][1]
        self.assertRaises(ValueError,self.verify)

    def test_missing_key(self):
        rgb = bytearray([255,215,180]*(320*224))
        self.assertRaises(ValueError,product.confirm,0,rgb,320,224)
        mask = list(product.switch_pixels(0,-40,320,224))
        for j in mask:
            rgb[j:j+3] = bytes([255,70,40])
        self.assertEqual(product.confirm(0,rgb,320,224),len(mask))
        self.assertRaises(ValueError,product.confirm,48,rgb,320,224)
        for j in product.switch_pixels(0,40,320,224):
            rgb[j:j+3] = bytes([255,70,40])
        self.assertRaises(ValueError,product.confirm,0,rgb,320,224)

    def test_specular_highlight(self):
        w,h = 1600,1120
        rgb = bytearray([240,210,185])*(w*h)
        x,y = product.projection(0,w,h,(-40,195,20))
        for j in product.switch_pixels(0,-40,w,h):
            # The top highlight can cover the horizontal face. The visible
            # red vertical face still identifies the correct switch.
            if j//(3*w) > y+8:
                rgb[j:j+3] = bytes([232,83,22])
        self.assertGreater(product.confirm(0,rgb,w,h),100)
        self.assertEqual(tuple(rgb[(int(y)*w+int(x))*3:(int(y)*w+int(x))*3+3]),(240,210,185))


if __name__ == "__main__":
    unittest.main()
