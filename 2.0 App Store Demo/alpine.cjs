const {chromium}=require('/Users/micah/.npm/_npx/e41f203b7505f1fb/node_modules/playwright'),fs=require('fs')
const folders=['04 Daybreak','05 Trail','06 Aurora'],files=['01-Today','03-Add-Food','02-Progress','04-Goals']
function landscape(k){
let seed=3981+k*100,r=()=>((seed=seed*16807%2147483647)/2147483647),s='',shift=[0,235,55][k]
let grad=(id,colors,v=false)=>'<linearGradient id="'+id+'" '+(v?'x2="0" y2="1"':'')+'>'+colors.map((c,i)=>'<stop offset="'+i/(colors.length-1)+'" stop-color="'+c+'"/>').join('')+'</linearGradient>'
let pal=[
['#503b73 #234f86 #096984 #175874 #87455a #27284f #0d1842','#ff9e81 #ffdfac #abe6e3 #f9e2a8 #ffac5d #b699cc #5067b0','#76507b #40888e #c2694a #39407c','#593866 #225e5a #975044 #2f3568','#311f49 #123b36 #633440 #111e42'],
['#ffd794 #ffe2ad #c8e3d6 #8dcfc6 #f7d6a2 #f4916c #dd8170','#ffeac0 #ffeece #ffedbc #ffcf91','#c16a45 #5c9483 #a66848 #80506a','#854438 #286660 #774135 #463953','#183f3a #0d3a37 #202f39 #1e293e'],
['#070d2b #171434 #0a1541 #1b103e','#17858b #44649a #573f99 #138499','#1d4862 #2d3268 #342f70 #1f4870','#193052 #241e54 #21215a #153754','#070f28 #101239 #131331 #07192c']][k]
let path=(d,c,op=1)=>s+='<path d="'+d+'" fill="'+c+'" opacity="'+op+'"/>',circle=(x,y,z,c,op=1)=>s+='<circle cx="'+x+'" cy="'+y+'" r="'+z+'" fill="'+c+'" opacity="'+op+'"/>',g=n=>'url(#g'+n+')'
s='<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1760 956"><defs>'+pal.map((p,i)=>grad('g'+i,p.split(' '))).join('')+'<linearGradient id="fade" x2="0" y2="1"><stop stop-color="white" stop-opacity="0"/><stop offset=".39" stop-color="white"/></linearGradient><mask id="m"><rect width="1760" height="956" fill="url(#fade)"/></mask></defs><rect width="1760" height="956" fill="'+g(0)+'"/><rect width="1760" height="956" fill="'+g(1)+'" mask="url(#m)"/>'
if(k===2)for(let j=0;j<80;j++){let h=215+j*2;path('M-40 '+h+' Q160 '+(h+145)+' 390 '+(h-30)+' T820 '+(h-14)+' T1220 '+(h+40)+' T1800 '+(h-64)+' V'+(h+5)+' Q1480 '+(h+260)+' 1220 '+(h+44)+' T820 '+(h-10)+' T390 '+(h-26)+' Q160 '+(h+149)+' -40 '+(h+4)+'Z',j<44?'#54ffd8':'#bb90ff',.012)}
if(k!=1)for(let i=0;i<1150;i++){let x=r()*1760,y=r()*345;if(k==0&&x>310&&x<1290)continue;circle(x,y,r()**4*1.6+.32,'white',.35+r()*.62)}
if(k==0||k==1){
let x=k?410:104,y=k?289:258;circle(x,y,k?124:57,'#fff7c7');for(let j=1;j<6;j++)circle(x,y,(k?124:57)+j*11,'#fff7c7',.047)
for(let j=0;j<19;j++){let x=350+r()*930,y=188+r()*107+shift*.44,w=20+r()*110;path('M'+x+' '+y+'q'+w/3+' -4 '+w*.44+' -12t'+w*.3+' 3l'+w*.35+' 9Z','#fff9df',.42)}
for(let i=0;i<7;i++){let x=514+i*32,y=212+shift*.3+Math.sin(i*.7)*23;path('M'+x+' '+y+'q7 -1 11 4q6 -8 14 -7q-9 3 -13 11Z','#23405b',.83)}
}else{path('M1463 185 A40 40 0 1 0 1503 243 A47 47 0 0 1 1463 185','#fff4d9')}
if(!k)circle(1526,202,24,'#fffbdb')
s+='<g transform="translate(0 '+shift+')">'
for(let j=0;j<3;j++){
let d='M-100 960',x=-100,prev=360+j*100,faces=[]
while(x<1760){let w=105+r()*177,y=296+j*88+r()*77,h=y-(40+r()*112),p=x+w*(.28+r()*.41);d+=' L'+x+' '+prev+' L'+p+' '+h+' L'+(x+w)+' '+y
faces.push([x,prev,p,h,x+w,y]);prev=y;x+=w}
path(d+' V960Z',g(j+2))
for(let [x,b,p,h,e,y] of faces){
path('M'+p+' '+h+'L'+e+' '+y+'L'+(p+10)+' '+(y+32)+'l12 -46Z','#071732',.18)
if(!j){let l=p+(x-p)*.34,a=h+(b-h)*.34,t=p+(e-p)*.29,z=h+(y-h)*.29;path('M'+p+' '+h+'L'+t+' '+z+'L'+(p+12)+' '+(z-7)+'L'+(p-2)+' '+(h+39)+'L'+(p-6)+' '+(h+20)+'L'+l+' '+a+'Z','#fff6e5',.85)}}
}
if(k!=1){path('M720 470H1480L1700 956H170Z',g(1),.86);for(let j=0;j<330;j++){let x=700+r()*750,y=477+r()*430;path('M'+x+' '+y+'h'+(r()*90)+'l-13 2h-52Z','#fff5db',r()*.46)}}
for(let j=0;j<3;j++){
let d='M-10 960',trees=[]
for(let x=-10;x<=1780;x+=6){let y=484+j*85+Math.sin(x/119+j)*57+Math.sin(x/53)*22+(k==1?0:Math.max(0,295-Math.abs(x-1075)*.65));d+=' L'+x+' '+y;trees.push([x,y])}
path(d+'V960Z',j===2?(k===1?'#0b2b30':'#08152c'):g(4))
for(let [x,y] of trees){let z=(.15+r()*.8)*[.6,1.25,2.45][j];s+='<path transform="translate('+x+' '+(y+7)+') scale('+z+')" d="M0 -100L-8 -61L-4 -65L-13 -36L-7 -39L-19 -10L-12 -14L-22 7H22L12 -14L19 -10L7 -39L13 -36L4 -65L8 -61Z" fill="'+(j===0?'#18334a':k===1?'#0b2b30':'#08152c')+'" opacity=".94"/>'}
}
return s+'</g></svg>'}
const scenes=folders.map((_,k)=>'data:image/svg+xml;base64,'+Buffer.from(landscape(k)).toString('base64'))
function card(k,i){
let headlines=[['Track calories<br>and macros','Log the foods<br>you love','See your week<br>at a glance','Set your own<br>macro goals'],['Calories<br><i>at a glance.</i>','Your favorites,<br><i>ready to log.</i>','A week<br><i>in review.</i>','Goals that<br><i>fit your life.</i>'],['Track your<br>macros','Find foods<br>fast','Compare<br>daily calories','Choose<br>your goal']]
let url='../2.0 App Store Screenshots/iPhone/'+(k==2||(!k&&i===3)?'Dark':'Light')+'/'+files[i]+'.png',w=[334,270,280][k],y=[347,64,277][k],rot=k===1?[-6,5,-4,6][i]:0
let [a,b]=[[239,304],[94,146],[134,382],[252,315]][i],top=y+(a+b)*w/736-(b-a)*.54+[6,-1,2,-4][i]
return `<section class="v${k}" style="background:url('${scenes[k]}') -${i*440}px 0/1760px 956px"><h1>${headlines[k][i]}</h1>
<div class="phone" style="width:${w}px;top:${y}px;transform:translateX(-50%) rotate(${rot}deg)"><img src="${url}"><div class="island"></div></div>
${k===2?`<div class="zoom" style="top:${top}px;height:${(b-a)*1.08}px"><img src="${url}" style="top:${-a*1.08}px"></div>`:''}</section>`}
let css=`*{box-sizing:border-box}body{margin:0;display:flex;gap:14px;background:#e1e6ef}section{width:440px;height:956px;flex:none;position:relative;overflow:hidden}svg{position:absolute;inset:0}h1{position:absolute;top:58px;width:100%;margin:0;text-align:center;font:800 53px/1.02 -apple-system,BlinkMacSystemFont,sans-serif;letter-spacing:-2.5px;color:white}.phone{position:absolute;left:50%;border-radius:15% / 7%;box-shadow:0 0 0 7px #08090c,0 0 0 9px #75777b,0 0 0 10px #262932,0 23px 44px 3px #09112855}.phone img{width:100%;display:block;border-radius:inherit}.island{position:absolute;top:1.2%;left:36%;width:28%;height:3.8%;border-radius:90px;background:black}.c1 h1{font: bold 56px/.99 Georgia;letter-spacing:-3px;color:#173e32;top:47px}.c1 i{font-weight:400;color:#23684a}.c2 h1{color:#111f3c;top:48px;font-size:57px;letter-spacing:-3px}.zoom{position:absolute;overflow:hidden;width:398px;left:21px;border-radius:21px;box-shadow:0 16px 30px #0006,0 0 0 1.5px #ffffff85;background:#192b54}.zoom img{width:397.44px;position:absolute}.rings{position:absolute;width:800px;height:800px;left:-180px;top:260px;border-radius:100%;background:repeating-radial-gradient(circle,#fff0 0 22px,#ffffff65 23px 24px)}`
css+=".v0 h1{top:45px;text-shadow:0 3px 23px #14295155}.v1 h1{top:734px;font:bold 54px/1.02 Georgia;color:#fff3d7}.v1 i{font-weight:400;color:#ffd393}.v2 h1{top:44px;font-size:57px}.v2 .zoom{border:1px solid #d4fdff99}"
;(async()=>{let browser=await chromium.launch({channel:'chrome'});for(let k=0;k<3;k++){let folder=folders[k];fs.mkdirSync(folder,{recursive:true});let html='<meta charset="utf-8"><style>'+css+'</style>'+files.map((_,i)=>card(k,i)).join('');fs.writeFileSync('layout.html',html)
for(let scale of [1,3]){let page=await browser.newPage({viewport:{width:1802,height:956},deviceScaleFactor:scale});await page.goto('file://'+process.cwd()+'/layout.html');if(scale===1)await page.screenshot({path:folder+'.jpg',quality:94});else for(let i=0;i<4;i++)await page.locator('section').nth(i).screenshot({path:folder+'/'+(i+1)+'-'+files[i].slice(3)+'.png'});await page.close()}}
fs.unlinkSync('layout.html');await browser.close()})()
