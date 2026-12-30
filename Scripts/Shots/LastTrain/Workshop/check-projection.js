const fs=require('node:fs')
const dir=process.argv[2]||'.'
const html=fs.readFileSync(dir+'/Last Train.html','utf8')
const objects=JSON.parse(fs.readFileSync(dir+'/Last Train.macpoly/scene.json','utf8')).objects
const extract=html.slice(html.indexOf('const camera='),html.indexOf('// A canvas patch'))
const {camera,eye,lensMatrix}=Function(extract+';return {camera,eye,lensMatrix}')()
function native(key){
 const obj=objects.find(o=>o.name===key && o.kind==='camera')
 const {rotation:[x,y,z,w],translation}=obj.transform
 if(translation.some((v,i)=>v!==eye[i]))throw Error('Camera centres differ')
 const r=[1-2*y*y-2*z*z,2*(x*y+w*z),2*(x*z-w*y)]
 const down=[-2*(x*y-w*z),-1+2*x*x+2*z*z,-2*(y*z+w*x)]
 const f=[-2*(x*z+w*y),-2*(y*z-w*x),-1+2*x*x+2*y*y]
 const [width,height]=camera[key], focal=obj.camera.focalLengthMM*width/obj.camera.sensorWidthMM
 const dot=(a,b)=>a.map((v,i)=>b[i]*v).reduce((a,b)=>a+b)
 return {ray:(i,j)=>f.map((n,a)=>n+r[a]*(i-width/2)/focal+down[a]*(j-height/2)/focal),
 pixel:ray=>[width/2+focal*dot(r,ray)/dot(f,ray),height/2+focal*dot(down,ray)/dot(f,ray)]}
}
for (const b of ['Midnight','Arcade']) for(const c of ['Umbrella','Supper']){
 const proj=native(b),zoom=native(c),m=lensMatrix(camera[b],camera[c])
 const [w,h]=camera[c],dx=w/52,dy=h/44
 const pixel=(x,y)=>[0,1].map(k=>(m[k]*x+m[k+4]*y+m[k+12])/(m[3]*x+m[7]*y+m[15]))
 let err=0,count=0
 for(let i=0;i<52;i++)for(let j=0;j<44;j++){
   let a=pixel(i*dx,j*dy),e=pixel((i+1)*dx,j*dy),g=pixel(i*dx,(j+1)*dy),d=pixel((i+1)*dx,(j+1)*dy)
   for(let xi=0;xi<=4;xi++)for(let yi=0;yi<=4;yi++){
     let x=xi/4,y=yi/4,p=proj.pixel(zoom.ray((i+x)*dx,(j+y)*dy))
     let q=[0,1].map(k=>x+y<=1?a[k]*(1-x-y)+e[k]*x+g[k]*y:d[k]*(x+y-1)+e[k]*(1-y)+g[k]*(1-x))
     err=Math.max(err,Math.hypot(p[0]-q[0],p[1]-q[1]));count++
   }
 }
 console.log(b,c,count,'samples, maximum error',err.toFixed(4),'pixels')
 if(err>.1)process.exitCode=1
}
