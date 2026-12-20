"""B27 drawing SVG/PDF. Exercise all three Grease Pencil operators with independent renderers."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import subprocess
import sys
import xml.etree.ElementTree as ET

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
PX = .0254/96
ORANGE, GREEN, BLUE = (255,85,0), (34,204,85), (85,119,153)
PANEL = [(60,30),(430,30),(430,150),(60,150)]
SIGNAL = [(100,230),(130,210),(250,275),(550,200)]


def check(test, message):
    if not test:
        raise ValueError(message)


def save(path, result):
    path.write_text(json.dumps(result, indent=2, sort_keys=True, allow_nan=False)+"\n")


def difference(vector, expected):
    check(len(vector) == len(expected), "channel length")
    return max(abs(x-y) for x,y in zip(vector,expected))


def linear(rgb):
    def decode(c):
        return ((c+.055)/1.055)**2.4 if c > .04045 else c/12.92
    return [decode(c/255) for c in rgb]+[1]


def blender(out):
    import bpy
    from mathutils import Euler
    version = bpy.app.version_string
    build = bpy.app.build_hash.decode()
    check((version,build) == ("5.3.1","6dba84d904e6"),"Use the pinned Blender 5.3.1 build")
    area = next(a for a in bpy.context.screen.areas if a.type == 'VIEW_3D')
    region = next(a for a in area.regions if a.type == 'WINDOW')
    errors = dict(positionPx=0, diameterPx=0, linearRGBA=0)
    with bpy.context.temp_override(area=area,region=region):
        bpy.ops.object.select_all(action='DESELECT')
        imported = bpy.ops.wm.grease_pencil_import_svg(filepath=str(out/"native.svg"),resolution=1,scale=1,
                                                        recenter_bounds=False)
        obj = bpy.context.object
        check(imported == {'FINISHED'} and obj.type == 'GREASEPENCIL',"Grease Pencil import")
        check([l.name for l in obj.data.layers] == ["Panel","Signal"],"GP layer names and order")
        for layer,closed,points,color,width in zip(obj.data.layers,[True,False],[PANEL,SIGNAL],[ORANGE,GREEN],[6,8]):
            strokes = layer.frames[0].drawing.strokes
            check(len(strokes) == 1 and strokes[0].cyclic == closed,"GP topology")
            stroke = strokes[0]
            check(len(stroke.points) == len(points),"GP knot count")
            if closed:
                errors['linearRGBA'] = max(errors['linearRGBA'],difference(stroke.fill_color,linear(BLUE)))
            for point,(x,y) in zip(stroke.points,points):
                pos = [value/PX for value in point.position]
                errors['positionPx'] = max(errors['positionPx'],difference(pos,[x,0,-y]))
                errors['diameterPx'] = max(errors['diameterPx'],abs(2*point.radius/PX-width))
                errors['linearRGBA'] = max(errors['linearRGBA'],difference(point.vertex_color,linear(color)))
        check(max(errors.values()) < .001,errors)
        # Calibrate the camera to the SVG top left, each exported pixel spans PX metres.
        scene = bpy.context.scene
        camera = scene.camera
        camera.rotation_euler = Euler((math.pi/2,0,0))
        camera.location = (320*PX,-1,-180*PX)
        camera.data.type = 'ORTHO'
        camera.data.ortho_scale = 640*PX
        scene.render.resolution_x,scene.render.resolution_y = 640,360
        area.spaces.active.region_3d.view_perspective = "CAMERA"
        bpy.context.view_layer.update()
        options = dict(use_uniform_width=True,selected_object_type='ACTIVE')
        svg = bpy.ops.wm.grease_pencil_export_svg(filepath=str(out/"blender.svg"),**options)
        pdf = bpy.ops.wm.grease_pencil_export_pdf(filepath=str(out/"blender.pdf"),**options)
        check(svg == pdf == {'FINISHED'},"GP export")
    save(out/"consumer.json",dict(version=version,build=build,maxImportError=errors,
                                  camera="640x360 orthographic",options=options))


def run(*command):
    return subprocess.run(command,check=True,timeout=120,stdout=subprocess.PIPE).stdout


def svg_pixels(out, stem):
    png = out/(stem+".png")
    run("rsvg-convert","-b","white","-o",png,out/(stem+".svg"))
    return run("ffmpeg","-v","error","-i",png,"-f","rawvideo","-pix_fmt","rgb24","-")


def pdf_pixels(out, stem, dpi, pages):
    pdf = out/(stem+".pdf")
    check(b"/Subtype /Image" not in pdf.read_bytes(), "unexpected raster image in PDF")
    run("pdftoppm","-r",str(dpi),pdf,out/stem)
    renders = sorted(out.glob(stem+"-*.ppm"))
    check(len(renders) == pages,"PDF page count")
    result = []
    for p in renders:
        kind,size,depth,data = p.read_bytes().split(b"\n",3)
        check((kind,size,depth) == (b"P6",b"640 360",b"255"),"PDF media box or orientation")
        result.append(data)
    return result


def inspect_pixels(data, shift=0, pressure=False, consumer=False):
    check(len(data) == 640*360*3,"image dimensions")
    def pixel(x,y):
        i = 3*(640*y+x)
        return tuple(data[i:i+3])
    check(difference(pixel(150,80),BLUE) < 3 and pixel(5,5) == (255,255,255),"fill/placement")
    if not consumer:
        check(difference(pixel(250,30),ORANGE) < 3, "orange contour")
        border = sum(difference(pixel(250,y),ORANGE) <= 15 for y in range(20,40))
        check(border == 6,"orange width")
    if pressure:
        widths = [sum(difference(pixel(x,y),GREEN) <= 65 for y in range(220,280)) for x in (120,300,480)]
        check(max(abs(w-32*(.1+.9*(x-100)/400)) for w,x in zip(widths,(120,300,480))) < 2, widths)
        return widths
    # The last leg runs from (250,275) to (550,200).
    ys = [y for y in range(160,360) if difference(pixel(390,y),GREEN) <= 100]
    if consumer:
        count = sum(1 for x in range(255,545)
                    if any(difference(pixel(x,y),GREEN) <= 190
                           for y in range(round(275-.25*(x-250))-2,round(275-.25*(x-250))+3)))
        check(count >= 100, "Blender PDF centerline")
        return count
    check(7 <= len(ys) <= 10 and abs(sum(ys)/len(ys)+.5-(240+shift)) <= 1, (ys,shift))
    return [min(ys),max(ys)]


def verify_return(out):
    artwork = json.loads((out/"return.mpdraw").read_text())
    layers = artwork["layers"]
    check([x["name"] for x in layers] == ["Panel","Signal"],"native layer names")
    check((artwork["width"],artwork["height"]) == (640,360),"native viewBox")
    material = {m["id"]:m for m in artwork["materials"]}
    strokes = [s for l in layers for s in l["exposures"][0]["strokes"]]
    check([s["closed"] for s in strokes] == [True,True,False],"Blender separates fill and outline")
    widths = [float(e.attrib["stroke-width"]) for e in ET.parse(out/"blender.svg").iter()
              if "stroke-width" in e.attrib]
    check(len(widths)==2 and min(widths)>0,"Blender widths")
    max_error = 0
    for i,(stroke,points,color) in enumerate(zip(strokes,[PANEL,PANEL,SIGNAL],[BLUE,ORANGE,GREEN])):
        check(len(stroke["points"]) == len(points),"native knot count")
        m = material[stroke["material"]]
        check(difference(m["fill" if i==0 else "color"],linear(color)) < .00001,"native linear color")
        check(m["width"] == (0 if i==0 else widths[i-1]),"emitted width mismatch")
        for knot,(x,y) in zip(stroke["points"],points):
            max_error = max(max_error,difference(knot["position"],[x,y,0]))
    check(max_error < .001,"native position")
    return dict(maxPositionErrorPx=max_error,sourceWidthsPx=[6,8],blenderSVGWidthsPx=widths,
                readerPreservesBlenderWidths=True,sourceWidthsSurviveBlenderExport=difference(widths,[6,8]) < .001,
                editableLayers=2,editableContours=len(strokes))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--products",type=Path,default=ROOT/".build/DerivedData/Build/Products/Release")
    parser.add_argument("--repo",type=Path,default=ROOT)
    parser.add_argument("--blender",type=Path,default=ROOT/".build/parity/p16-root/stable/Blender.app/Contents/MacOS/Blender")
    parser.add_argument("--output",type=Path,required=True)
    args = parser.parse_args()
    out = args.output.resolve()
    out.mkdir(parents=True,exist_ok=False)
    lib = args.products.resolve()
    exe = out/"ink"
    swift = HERE/"ink_vectors.swift"
    run("xcrun","swiftc","-j","1","-target","arm64-apple-macos15.0","-swift-version","6","-module-cache-path",
        out/"cache","-parse-as-library","-I",lib,"-I",args.repo.resolve()/"Sources/PolyGeometry/include",
        swift,"-L",lib,"-lPolyExchange","-lPolyStorage","-lPolyEvaluation","-lPolyCore","-lPolyGeometry",
        "-lc++","-lz","-o",exe)
    run(exe,"start",out)
    with (out/"blender.log").open("wb") as log:
        subprocess.run([args.blender.resolve(),"-b","--factory-startup","--disable-autoexec","-t","1",
                        "--python-exit-code","1","--python",Path(__file__).resolve(),"--",out],
                       stdout=log,stderr=subprocess.STDOUT,check=True,timeout=90,cwd=out)
    run(exe,"return",out)
    report = dict(consumer=json.loads((out/"consumer.json").read_text()),nativeReturn=verify_return(out))
    report["greenVerticalSpanAt390"] = dict(svg=inspect_pixels(svg_pixels(out,"native")),
        pdf=[inspect_pixels(page,shift=30*i) for i,page in enumerate(pdf_pixels(out,"native",96,3))])
    report["pressureWidthsAt120_300_480"] = dict(svg=inspect_pixels(svg_pixels(out,"pressure"),pressure=True),
        pdf=inspect_pixels(pdf_pixels(out,"pressure",96,1)[0],pressure=True))
    report["blenderPDFGreenSamplesOf290"] = inspect_pixels(pdf_pixels(out,"blender",72,1)[0],consumer=True)
    files = [swift,Path(__file__).resolve(),lib/"libPolyExchange.a",out/"native.svg",out/"blender.svg"]
    report["sha256"] = {p.name: hashlib.sha256(p.read_bytes()).hexdigest() for p in files}
    save(out/"report.json",report)
    print(out/"report.json")


if __name__ == "__main__":
    if "--" in sys.argv:
        blender(Path(sys.argv[-1]))
    else:
        main()
