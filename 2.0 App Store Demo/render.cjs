const {chromium}=require('/Users/micah/.npm/_npx/e41f203b7505f1fb/node_modules/playwright'),fs=require('fs')
const folders=['01 Alpine','02 Fresh','03 Focus'],files=['01-Today','03-Add-Food','02-Progress','04-Goals']
const copy=[
['Track calories<br>and macros','Log your<br>favorite foods','See your week<br>at a glance','Set your own<br>macro goals'],
['Calories<br><i>at a glance.</i>','Log a meal<br>in <i>just a few taps.</i>','Get to know<br><i>your patterns.</i>','Eat toward<br><i>your goals.</i>'],
['Track calories<br>and macros','Find foods<br>you eat often','Compare<br>your days','Choose your<br>calorie goal']]
function alpine(i){
let seed=55+i,r=()=>((seed=seed*16807%2147483647)/2147483647),s=''
for(let j=0;j<120;j++)s+='<circle cx="'+r()*440+'" cy="'+r()*385+'" r="'+(.2+r()*.85)+'" opacity="'+r()+'" fill="white"/>'
s+='<circle cx="'+[70,380,66,375][i]+'" cy="370" r="45" fill="#fff4cd"/>'
for(let k=0;k<6;k++){
let y=420+k*61,c=['#ac96a2','#837e9d','#60688c','#344d75','#21395b','#102343'][k],path='M-10 960',points=[]
for(let j=-10;j<=455;j+=5){let h=y+Math.sin(j/48+k+i*2)*48+Math.cos(j/23-k)*13+r()*6;path+=' L'+j+' '+h;points.push([j,h])}
s+='<path d="'+path+'V960Z" fill="'+c+'"/>'
if(k>1)for(let [x,h] of points){let z=(r()*.9+.15)*k*k*3;s+='<path fill="'+c+'" transform="translate('+x+' '+(h+12)+') scale('+z/100+')" d="M0 -100L-9 -53L-5 -57L-14 -24L-9 -29L-18 5H18L9 -29L14 -24L5 -57L9 -53Z"/>'}
}
return '<svg viewBox="0 0 440 956">'+s+'</svg>'}
function fruit(i){
let orange='<circle r="102" fill="#ff943a"/><circle r="93" fill="#fff1c6"/>'
for(let j=0;j<10;j++)orange+='<path transform="rotate('+j*36+')" fill="#ffad39" d="M-2 -12L-2 -79Q-2 -91 -15 -87Q-40 -82 -47 -72Q-53 -67 -47 -60Z"/>'
let leaves='<path fill="#256748" d="M0 0Q-110 -10 -102 -130Q1 -112 0 0"/><path fill="#7ca943" d="M0 0Q-5 -92 82 -102Q98 -25 0 0"/><path d="M-80 -98L0 0L65 -83" fill="none" stroke="#cedc82" stroke-width="3"/>'
let berry='<circle r="69" fill="#5265a5"/><circle r="53" cx="-11" cy="-8" fill="#657bbb"/><path d="M-35 -15L-15 -19L-10 -40L0 -21L23 -24L10 -6L20 10L0 5L-16 19L-15 -2Z" fill="#273966"/>'
let s='',shapes=[orange,leaves,berry]
;[[6,306,1],[421,252,.85],[402,420,1.08],[6,615,1.2],[440,805,1.15],[40,938,1]].forEach(([x,y,z],j)=>s+='<g transform="translate('+x+' '+y+') rotate('+(j*74+i*27)+') scale('+z+')">'+shapes[(j+i)%3]+'</g>')
return '<svg viewBox="0 0 440 956">'+s+'</svg>'}
function card(k,i){
let url='../2.0 App Store Screenshots/iPhone/'+(k===2?'Dark':'Light')+'/'+files[i]+'.png',w=[293,342,294][k],y=[232,266,241][k],rot=k===1?[-5,5,-5,5][i]:0
let [a,b]=[[239,304],[94,146],[220,377],[252,315]][i]
let bg=k==0?'linear-gradient(#0d2045,#355f96 24%,#ffc299 43%,#102343 78%)':k==1?['#fff3d9','#f4f5db','#ffeadc','#fff2d8'][i]:['#b3cfff','#ffbc95','#c8b9ff','#a8e7d3'][i]
return `<section class="c${k}" style="background:${bg}">${k==0?alpine(i):k==1?fruit(i):'<div class="rings"></div>'}
<h1>${copy[k][i]}</h1>
<div class="phone" style="width:${w}px;top:${y}px;transform:translateX(-50%) rotate(${rot}deg)"><img src="${url}"><div class="island"></div></div>
${k==2?`<div class="zoom" style="top:${y+[2,-5,6,0][i]+(a+b)/2*w/368-(b-a)*.54}px;height:${(b-a)*1.08}px"><img src="${url}" style="top:${-a*1.08}px"></div>`:''}</section>`}
let css=`*{box-sizing:border-box}body{margin:0;display:flex;gap:14px;background:#e1e6ef}section{width:440px;height:956px;flex:none;position:relative;overflow:hidden}svg{position:absolute;inset:0}h1{position:absolute;top:58px;width:100%;margin:0;text-align:center;font:800 53px/1.02 -apple-system,BlinkMacSystemFont,sans-serif;letter-spacing:-2.5px;color:white}.phone{position:absolute;left:50%;border-radius:15% / 7%;box-shadow:0 0 0 7px #08090c,0 0 0 9px #75777b,0 0 0 10px #262932,0 23px 44px 3px #09112855}.phone img{width:100%;display:block;border-radius:inherit}.island{position:absolute;top:1.2%;left:36%;width:28%;height:3.8%;border-radius:90px;background:black}.c1 h1{font: bold 56px/.99 Georgia;letter-spacing:-3px;color:#173e32;top:47px}.c1 i{font-weight:400;color:#23684a}.c2 h1{color:#111f3c;top:48px;font-size:57px;letter-spacing:-3px}.zoom{position:absolute;overflow:hidden;width:398px;left:21px;border-radius:21px;box-shadow:0 16px 30px #0006,0 0 0 1.5px #ffffff85;background:#192b54}.zoom img{width:397.44px;position:absolute}.rings{position:absolute;width:800px;height:800px;left:-180px;top:260px;border-radius:100%;background:repeating-radial-gradient(circle,#fff0 0 22px,#ffffff65 23px 24px)}`
;(async()=>{let browser=await chromium.launch({channel:'chrome'});for(let k=0;k<3;k++){let folder=folders[k];fs.mkdirSync(folder,{recursive:true});let html='<meta charset="utf-8"><style>'+css+'</style>'+files.map((_,i)=>card(k,i)).join('');fs.writeFileSync('layout.html',html)
for(let scale of [1,3]){let page=await browser.newPage({viewport:{width:1802,height:956},deviceScaleFactor:scale});await page.goto('file://'+process.cwd()+'/layout.html');if(scale===1)await page.screenshot({path:folder+'.jpg',quality:94});else for(let i=0;i<4;i++)await page.locator('section').nth(i).screenshot({path:folder+'/'+(i+1)+'-'+files[i].slice(3)+'.png'});await page.close()}}
fs.unlinkSync('layout.html');await browser.close()})()
