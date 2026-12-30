"""Typeset original shop fronts directly into a UV atlas using the local Japanese fonts."""
from PIL import Image,ImageDraw,ImageFont
import json,glob,random
r=random.Random(86)
surface=Image.new('RGB',(2048,2048))
draw=ImageDraw.Draw(surface)
atlas={}
def text(x,y,txt,size,color,weight=6,serif=False):
    fonts=glob.glob('/System/Library/Fonts/*'+('明朝' if serif else '角*')+'*W'+str(weight)+'.ttc')
    if not fonts:fonts=glob.glob('/System/Library/Fonts/*W6.ttc')
    f=ImageFont.truetype(fonts[0],size)
    a,b,c,d=draw.textbbox((0,0),txt,font=f)
    draw.text((round(x-(a+c)/2),round(y-(b+d)/2)),txt,font=f,fill=color)
def rect(x,y,w,h,c):draw.rectangle((x,y,x+w-1,y+h-1),fill=c)
def plate(name,x,y,w,h,bg):
    atlas[name]=[x+2,y+2,x+w-2,y+h-2]
    rect(x,y,w,h,bg)
iv='#ffdca4';cya='#52edfc';red='#ff3020';black='#08080d';white='#ccfaff';pink='#ff336e';lemon='#ffb015'
for i,(n,v,en,bg,fg) in enumerate([
('noodle','中華そば','KUROSE', '#cc1104',iv),('sound','深夜放送','FM 88.1',black,cya),('med','電脳外科','CLINIC',white,'#05252e'),('hotel','ホテル星','HOTEL',black,pink),
('bar','酒場 月','IZAKAYA',iv,'#220d02'),('neon','ネオン街','N E O N','#080821',red),('bath','ゆの湯','SENTO','#092133',white),('food','焼き鳥','YAKITORI','#fe4008',black),
('record','中古音盤','VINYL',black,lemon),('tech','義体修理','REPAIR','#024669',white),('eye','空中庭園','SKY  39',black,'#85ffc5'),('rail','黒瀬駅','KUROSE','#01554c',white),
('music','夜光虫','CLUB','#370536','#ff69ab'),('rent','貸事務所','03 481',white,'#0a192e'),('tea','純喫茶','COFFEE',black,'#ff7242'),('sake','生ビール','BEER',red,iv)]):
    x=i*128;plate(n,x,0,128,608,bg)
    draw.rounded_rectangle((x+6,6,x+121,600),radius=7,outline=fg,width=2)
    for j,ch in enumerate(v):
        text(x+64,50+(490/len(v))*(j+.5),ch,98,fg,6 if i%3 else 8,i in (0,4,7,14))
    text(x+64,30,str(i+1).zfill(2)+'   /   K',14,fg,4)
    rect(x+18,547,92,2,fg);text(x+64,572,en,17,fg,6)
for i,(n,t,en,bg,fg) in enumerate([
('kuro','麺処　黒瀬','M E N D O K O R O     /     K U R O S E','#1a0904',iv),('laundry','コインランドリー','2 4 H       C O I N   L A U N D R Y','#013047',cya),
('station','黒瀬駅　南口','K U R O S E    S T A T I O N     /     S O U T H','#004741',white),('ramen','らーめん','自 家 製 麺    •    営 業 中','#cf1604',iv),
('sale','営業中','O  P  E  N',black,red),('cyber','夜間診療','N I G H T   C L I N I C','#012c36',white),('live','月光レコード','G E K K O   R E C O R D S',black,lemon),('market','ミライ商店','2 4 / 7     M I R A I    S T O R E','#01342c','#69ffb2'),
('last','00:17   終電','L A S T    T R A I N      >     S H I N J U K U',black,'#ffa024'),('drinks','天然水','S O D A     /    C O L D    D R I N K S','#043688',white),('street','黒瀬三丁目','K U R O S E    3   C H O M E','#052357',white),('city','東都交通','T O T O    •    T R A N S I T',iv,black)]):
    x=i%4*512;y=608+i//4*192;plate(n,x,y,512,192,bg)
    draw.rectangle((x+7,y+7,x+504,y+184),outline=fg,width=2)
    text(x+256,y+80,t,min(107,440//len(t)),fg,8 if i%2 else 6,i in (0,3,6))
    text(x+256,y+155,en,19,fg,4)
for i,txt in enumerate(['醤油そば','塩そば','味噌らーめん','豚骨そば','餃子','生ビール','替え玉','焼豚丼']):
    x=i*78;y=1184;plate('m'+str(i),x,y,78,330,iv)
    for j,c in enumerate(txt):text(x+39,y+37+38*j,c,34,black,6,True)
    text(x+39,y+296,str([850,850,950,980,450,600,150,450][i]),24,'#a11200')
for i in range(12):
    x=624+112*i;y=1184
    bg,fg=r.choice([(white,black),(red,iv),(cya,black),(lemon,black),(black,lemon),(pink,white)])
    plate('label'+str(i),x,y,112,330,bg)
    text(x+56,y+50,'新発売',24,fg)
    for j,c in enumerate(['珈琲','ラムネ','強炭酸','果汁','緑茶','ミルク'][i%6]):text(x+56,y+110+j*54,c,52,fg,8)
    for j in range(6):rect(x+14,y+266+j*5,r.randint(40,87),2,fg)
for i in range(8):
    x=256*i;y=1514
    bg,fg=[(iv,red),(black,iv),('#033551',white),('#bb1301',iv),(white,'#051a38'),(black,pink),('#ffb531',black),('#2c0a0a',iv)][i]
    plate('poster'+str(i),x,y,256,532,bg)
    text(x+128,y+46,['限定','立入禁止','欠番','新発売','乗車券','夜行','工事中','本日の'][i],45,fg,8)
    for j in range(16):
        draw.arc((x+26+j*3,y+98+j*3,x+230-j*3,y+306-j*3),i*13,270+i*13,fill=fg,width=2)
    text(x+128,y+206,['特','×','空','新','急','月','止','鮮'][i],84,fg,8)
    text(x+128,y+338,['朝まで','関係者以外','第七地区','極上の味','地下鉄','金曜深夜','通行注意','おすすめ'][i],34,fg)
    for j in range(16):rect(x+19,y+380+j*6,r.randint(126,219),r.randint(1,3),fg)
    text(x+128,y+500,'03  4280  00'+str(i)+'0',18,fg)
surface.save('Lettering.png')
json.dump(atlas,open('type.json','w'))
