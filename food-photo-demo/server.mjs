import http from 'node:http'
import {readFile} from 'node:fs/promises'
const images=new Map()
async function load(code){
 const opt={headers:{'User-Agent':'CanopyPhotoDemo/1.0 (local prototype)'},signal:AbortSignal.timeout(9000)}
 const r=await fetch('https://world.openfoodfacts.org/api/v2/product/'+code+'.json?fields=product_name,image_front_small_url,image_front_url',opt)
 if(!r.ok)throw Error('Missing product')
 const {product:p}=await r.json()
 const u=new URL(p.image_front_small_url||p.image_front_url)
 if(u.origin!=='https://images.openfoodfacts.org')throw Error('Unknown host')
 const im=await fetch(u,{...opt,redirect:'error'})
 const type=im.headers.get('content-type')?.split(';')[0]
 if(!im.ok||!['image/jpeg','image/png','image/webp'].includes(type))throw Error('Invalid photo')
 const bytes=Buffer.from(await im.arrayBuffer())
 if(bytes.length>2000000)throw Error('Too large')
 return {name:p.product_name,src:'data:'+type+';base64,'+bytes.toString('base64')}
}
http.createServer(async(req,res)=>{
 res.setHeader('Cache-Control','no-store')
 if(req.url==='/'){res.setHeader('Content-Type','text/html; charset=utf-8');return res.end(await readFile(new URL('index.html',import.meta.url)))}
 const code=req.url.match(/^\/photo\/(\d{8,14})$/)?.[1]
 if(!code||req.method!=='GET'){res.writeHead(404);return res.end()}
 const hit=images.has(code)
 if(!hit){if(images.size>=50)images.delete(images.keys().next().value);images.set(code,load(code))}
 try{const data=await images.get(code);res.setHeader('Content-Type','application/json');res.end(JSON.stringify({...data,via:hit?'Server cache':'Open Food Facts'}))}
 catch{images.delete(code);res.writeHead(502);res.end()}
}).listen(8719,'127.0.0.1',()=>console.log('http://127.0.0.1:8719/'))
