"""A still life for comparing plain and finished surfaces in the same light."""
from kit import box, cylinder, lathe, torus, sphere, Mesh
from math import pi, sin, cos

def build(s):
    s.tool("scene_new",template="empty",name="Still Life")
    s.camera = "Portrait"
    s.material("Oak table", [.31,.135,.047], .44)
    s.material("Limestone", [.53,.435,.33], .54)
    s.material("Brass", [.95,.54,.18], .26, .94)
    s.material("Midnight teal plaster", [.018,.071,.073], .65)
    s.material("Oiled walnut", [.17,.058,.022], .42)
    s.material("Leaf", [.09,.16,.045], .6)
    s.mesh("Oak console",box(10,.2,6,.018),"Oak table",(0,-.2,-1.2))
    s.mesh("Wall",box(14,9,.1),"Midnight teal plaster",(0,-.2,-1.82))
    profile=[(0,0),(.29,0),(.315,.023),(.325,.067),(.36,.098),(.456,.185),(.505,.30),(.52,.44),(.518,.53),(.492,.665),(.445,.77),(.378,.87),(.26,.97),(.211,1.045),(.177,1.17),(.179,1.25),(.204,1.275),(.204,1.315),(.156,1.315),(.14,1.21),(.19,1.07),(.36,.85),(.448,.64),(.461,.36),(.32,.17),(0,.11)]
    s.mesh("Limestone vase",lathe(profile,112),"Limestone",(-.46,0,-.27))
    s.mesh("Vase collar",torus(.197,.011),"Brass",(-.46,1.279,-.27))
    s.mesh("Fluted brass pot",lathe([(0,0),(.215,0),(.253,.023),(.253,.52),(.243,.536),(.197,.536),(.197,.02),(0,.02)],96),"Brass",(.66,0,-.36))
    s.mesh("Walnut top",cylinder(.218,.075,80,bevel=.012),"Oiled walnut",(.66,.53,-.36))
    s.mesh("Finial",sphere(.048),"Brass",(.66,.628,-.36))
    s.mesh("Turned walnut bowl",lathe([(0,0),(.23,0),(.236,.04),(.35,.076),(.428,.134),(.477,.232),(.482,.278),(.465,.285),(.446,.277),(.408,.187),(.317,.125),(.206,.086),(0,.08)],116),"Oiled walnut",(.308,0,.43))
    s.mesh("Inlaid brass",torus(.479,.006),"Brass",(.308,.253,.43))
    for i,(x,z,r) in enumerate([(.22,.4,.15),(.465,.5,.121),(.345,.61,.097)]):
        s.mesh("Stone %d"%i,sphere(r),"Limestone",(x,.09+r,z))
    for i,(x,y,z,a) in enumerate([(-.465,1.22,-.27,-32),(-.52,1.22,-.27,42),(-.42,1.22,-.27,-67)]):
        twig=Mesh().join(cylinder(.008,.86,10),(0,0,0))
        leaves=Mesh()
        for j in range(8):
            side=(-1)**j
            leaves.join(sphere(.105,24,12),(side*.069,.18+.087*j,.018*sin(j)),(0,16*j,side*-46),(.33,1.2,.115))
        s.mesh(f"Stem {i}",twig,"Oiled walnut",(x,y,z),(0,0,a))
        s.mesh(f"Olive leaves {i}",leaves,"Leaf",(x,y,z),(0,0,a))
    s.tool("environment_set", preset="studio",ambientIntensity=.18,exposureStops=0)
    for name,pos,col,power,w,h in [("Window",[-2.8,3.5,1.5],[1,.90,.74],21,1.7,2.7),("Strip",[2.2,2,-.9],[.75,.9,1],8,.45,2.3)]:
        s.tool("object_add_light",name=name,kind="area",position=pos,target=[0,.62,0],color=col,intensity=power,width=w,height=h,castsShadows=True)
    s.tool("object_add_camera",name=s.camera,position=[1.64,1.85,4.9],target=[-.07,.90,-.04],focalLengthMM=44,setActive=True)
