"""Author two SVG cels for MacPoly's vector reader, using editable named layers."""
import math
from pathlib import Path
import random
import sys


def sheet(directory):
    sky = "173453"
    snow, gold, glow = "ffeccc", "ffb74b", "fff5b3"
    brick, rust, vermilion = "ac3326", "751f2a", "f2582d"
    dark, navy, blue, teal = "101931", "162442", "285075", "367181"
    scene = []

    def layer(name):
        if scene:
            scene.append('</g>')
        scene.append(f'<g id="{name}">')

    def save(filename):
        xml = '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="640" viewBox="0 0 1024 640">\n'
        (directory/filename).write_text(xml+'\n'.join(scene)+'\n</g>\n</svg>\n')
        scene.clear()

    def shape(tag, color, attrs):
        scene.append(f'<{tag} fill="#{color}" {attrs}/>')

    def rect(x,y,w,h,c):
        shape("rect",c,f'x="{x}" y="{y}" width="{w}" height="{h}"')

    def oval(x,y,w,h,c):
        shape("ellipse",c,f'cx="{x}" cy="{y}" rx="{w}" ry="{h}"')

    def disk(x,y,r,c):
        shape("circle",c,f'cx="{x}" cy="{y}" r="{r}"')

    def path(c, d):
        shape("path",c,f'd="{d} Z"')

    def line(c,w,d):
        scene.append(f'<path fill="none" stroke="#{c}" stroke-width="{w}" d="{d}"/>')

    rng = random.Random(13)
    layer("Twilight")
    rect(0,0,1024,640,sky)
    for i in range(9):
        rect(0,112+22*i,1024,340,["214463","295275","3e6280","696f89","a57a82",
                                      "e48066","ff9552","ffb358","ffd38a"][i])
    for i in range(94):
        x,y=rng.randint(1,1024),rng.randint(1,168)
        disk(x,y,rng.uniform(0.55,1.85),snow)
        if i%11==0:
            line(snow,0.8,f"M{x} {y-5}v10")
            line(snow,0.8,f"M{x-4} {y}h8")
    disk(732,209,145,"ffaf47")
    disk(732,209,135,"ffe3a2")
    layer("Cirrus")
    for x,y,w in [(630,164,196),(694,177,165),(507,221,161),(77,169,251),(868,134,176)]:
        path("ffcf91",f"M{x} {y} q{w*0.25} -4 {w*0.39} -3 q14 -7 28 -2 L{x+w} {y} L{x+w*0.4} {y+2}")
    layer("Far ridge")
    path("6d4965","M-2 312 L66 275 98 294 190 242 255 271 410 215 529 286 638 241 659 254 740 195 850 282 1000 218 1030 244 V530 H-2")
    path("e4a794","M570 271 L638 241 659 254 740 195 769 219 743 209 729 231 721 225 686 257 661 261 637 252")
    layer("Glacier")
    path("284362","M-2 303 L113 216 134 225 233 121 356 273 420 299 498 250 551 291 584 282 729 391 838 239 882 253 962 161 1030 203 V530 H-2")
    path("466787","M-2 315 L113 216 94 270 141 248 233 121 194 237 212 217 154 308 114 305 -2 389")
    path("f29870","M-2 303 L113 216 134 225 233 121 314 221 248 178 264 209 222 162 194 232 200 200 141 251 163 209 133 235 117 231 108 254 90 250")
    path("ffdeae","M165 194 L233 121 222 160 209 162 195 200 198 174 162 210")
    path("f9b57d","M744 364 L838 239 882 253 962 161 1030 203 967 186 976 218 947 202 892 274 895 250 845 267 835 256")
    path("1c3554","M-2 310 L66 369 169 319 190 336 294 246 378 359 493 307 640 384 787 317 987 231 1030 273 V531 H-2")
    layer("Woodline")
    for x in range(-10,1050,12):
        h = rng.randint(30,94)
        top = int(295+85*math.sin(x*0.004)-h/2)
        path(navy,f"M{x} {top}l16 {h}h-32")
    rect(0,377,1024,184,navy)
    layer("Lake")
    rect(0,412,1024,216,teal)
    for i in range(44):
        rect(rng.randint(-80,955),rng.randint(412,618),rng.randint(12,135),rng.randint(1,4),
             rng.choice([blue,"63918e","8faca1"]))
    layer("Pines")
    for x,h in [(-8,252),(56,202),(114,168),(158,122),(199,135),(897,219),(976,242),(1024,301)]:
        rect(x-4,535-h,8,h+24,dark)
        for i in range(5):
            y = int(527-h+i*h*0.163)
            r = int((0.075+0.026*i)*h)
            path(dark,f"M{x} {y-13}l{r} {int(0.31*h)} -{r} -11 -{r} 11")
    save("Valley.svg")

    layer("Trestle")
    rect(-800,545,1824,10,"93686a")
    rect(-800,553,1824,29,dark)
    for x in range(-852,1140,92):
        rect(x,555,81,11,blue)
        rect(x+6,565,72,3,teal)
        line(dark,12,f"M{x} 581l86 72")
        line(dark,12,f"M{x} 581l-86 72")
        rect(x-7,579,14,70,dark)
    layer("Tender")
    rect(865,450,183,44,dark)
    rect(908,387,146,76,brick)
    rect(898,378,140,13,rust)
    rect(898,378,140,4,gold)
    for y in [395,442]:
        rect(915,y,130,3,gold)
    for i in range(21):
        disk(933+i*5,373-rng.randint(0,14),rng.randint(8,15),dark)
    for x in [935,999,786,849,307,364]:
        for r,c in [(33,dark),(27,"85939b"),(22,navy),(11,blue),(5,snow)]:
            disk(x,512,r,c)
    layer("Cab")
    rect(700,324,158,143,rust)
    rect(706,328,146,118,brick)
    for x in [721,784]:
        rect(x-5,342,58,57,dark)
        rect(x,346,48,49,gold)
        rect(x+3,349,42,36,glow)
        rect(x+20,346,5,52,rust)
        rect(x-3,378,54,4,rust)
    rect(689,306,180,19,dark)
    rect(693,317,174,3,vermilion)
    path(dark,"M715 306 L733 294 811 294 832 306")
    rect(710,410,136,3,gold)
    rect(710,435,136,3,vermilion)
    rect(760,416,38,16,rust)
    for x in [769,779,789]:
        disk(x,424,3,gold)
    layer("Boiler")
    rect(283,376,427,87,dark)
    rect(292,381,410,59,sky)
    rect(297,391,403,28,blue)
    rect(298,387,402,5,teal)
    rect(320,373,38,91,dark)
    rect(312,375,6,86,gold)
    rect(288,384,9,69,brick)
    for x in [381,475,570,667]:
        rect(x,376,10,80,rust)
        rect(x,376,6,66,gold)
    for x in [463,628]:
        oval(x,364,30,22,gold)
        rect(x-30,364,60,13,brick)
        rect(x-26,370,52,5,gold)
        line(snow,3,f"M{x-18} 357q7 -10 21 -9")
    line(rust,10,"M370 394H526V355H593V394H697")
    line(gold,4,"M370 393H526V354H593V393H697")
    rect(526,332,8,24,dark)
    path(gold,"M542 352H577Q569 348 569 337Q560 321 550 337Q550 346 542 352")
    rect(304,437,411,7,vermilion)
    line(gold,4,"M370 425H704")
    for x in range(383,692,22):
        disk(x,450,2,snow)
    layer("Chimney")
    path(dark,"M337 301H408L392 348V377H355V348")
    rect(332,297,81,14,dark)
    rect(334,301,77,4,gold)
    path(blue,"M347 315H369V348H360")
    rect(353,346,42,5,gold)
    rect(343,367,59,10,dark)
    layer("Lamp")
    rect(252,380,34,39,dark)
    rect(244,371,34,56,brick)
    rect(246,377,17,44,gold)
    rect(244,381,7,36,glow)
    path(dark,"M232 467H881V495H255L225 539H163L244 481")
    rect(223,458,656,17,brick)
    rect(224,459,657,5,vermilion)
    for i in range(5):
        x = 218 + 7*i
        line(brick,5,f"M{x} 487l-46 48")
    rect(160,533,86,8,vermilion)
    for x in range(240,866,34):
        disk(x,468,2,gold)
    layer("Wheels")
    for x in (452,567,682):
        for r,c in [(59,dark),(53,"d9aa70"),(49,brick),(39,navy)]:
            disk(x,486,r,c)
        for i in range(6):
            a = math.pi*i/6
            u,v = 40*math.cos(a),40*math.sin(a)
            line(vermilion,6,f"M{x-u} {486-v} L{x+u} {486+v}")
        for r,c in [(18,rust),(12,gold),(6,brick)]:
            disk(x,486,r,c)
    layer("Drive")
    line(dark,16,"M452 510H682")
    line(snow,8,"M452 510H682")
    for x in (452,567,682):
        disk(x,510,10,dark)
        disk(x,510,6,gold)
    save("Express.svg")


if __name__ == "__main__":
    sheet(Path(sys.argv[1]))
