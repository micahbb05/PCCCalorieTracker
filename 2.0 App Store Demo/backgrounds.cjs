const {chromium}=require('/Users/micah/.npm/_npx/e41f203b7505f1fb/node_modules/playwright'),fs=require('fs')
const folders=['07 Pacific','08 Meadow','09 Red Rock','10 Cloud Forest','11 Stratosphere'],files=['01-Today','03-Add-Food','02-Progress','04-Goals']
function landscape(k){
let seed=657+k,r=()=>((seed=seed*16807%2147483647)/2147483647),s='<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1760 956">',p=(d,c,o=1)=>s+='<path d="'+d+'" fill="'+c+'" opacity="'+o+'"/>',dot=(x,y,z,c,o=1)=>s+='<circle cx="'+x+'" cy="'+y+'" r="'+z+'" fill="'+c+'" opacity="'+o+'"/>',box=(x,y,w,h,c)=>s+='<rect x="'+x+'" y="'+y+'" width="'+w+'" height="'+h+'" fill="'+c+'"/>',group=(x,y,z)=>s+='<g transform="translate('+x+' '+y+') scale('+z+')">',end=()=>s+='</g>'
function gradient(name,colors,diag=0){s+='<linearGradient id="'+name+'" x2="'+diag+'" y2="1">'+colors.split(' ').map((c,i,a)=>'<stop offset="'+i/(a.length-1)+'" stop-color="'+c+'"/>').join('')+'</linearGradient>';return 'url(#'+name+')'}
box(0,0,1760,440,gradient('sky',['#073b60 #157a9a #88dbdc #ffefc6','#10483e #347e78 #a0d9be #fff2bb','#612438 #b24a41 #f78a51 #ffdb8a','#0c3245 #28566a #94b8ba #f8e9c6','#261452 #473b9d #8981ee #ffb4bc'][k]))
function birds(x,y,z){group(x,y,z);for(let i=0;i<5;i++){group(i*37,Math.sin(i*1.26)*13+i*4,.6+r()*.7);p('M0 0Q7 -2 12 5Q18 -6 29 -4Q18 -1 13 9Q6 1 0 0','#103347');end()}end()}
function ridge(y,h,f,c,noise=0){let d='M-10 965';for(let x=-10;x<=1770;x+=5)d+='L'+x+' '+(y+h*Math.sin(x/f+y)+h*.38*Math.sin(x/f*2.58+f)+noise*r());p(d+'V965Z',c)}
function sun(x,y,z){for(let i=3;i>0;i--)dot(x,y,z+i*14,'#ffefac',.08);dot(x,y,z,'#fff2bc')}
if(k===0){
sun(151,246,55);birds(650,204,.9);birds(1394,207,.6)
ridge(315,39,91,'#539aa0',3);box(0,314,1760,643,gradient('water','#5ad0ca #117e94 #073654'))
for(let j=0;j<1200;j++){let x=r()*1760,y=316+r()*631;p('M'+x+' '+y+'h'+(r()*48)+'l-6 1.5h-22Z','#fffcd8',r()*.6)}
for(let [x,y,z] of [[551,305,.65],[1160,312,1.13],[1464,306,.48]]){group(x,y,z);p('M-35 0H31L23 9H-27Z','#113852');p('M0 -6V-89Q-19 -48 -31 -6Z M4 -66L31 -6H4Z','#fff9da');end()}
p('M713 402L861 301L941 275L1026 293L1061 318L1116 340L1117 374Z','#195261')
group(954,285,.81);p('M-23 0L-12 -90H12L23 0','#fff3d2');p('M-19 -30L-16 -54H16L19 -30','#ed6251');box(-12,-109,24,19,'#ffe286');p('M-21 -108L0 -126L21 -108M-20 -90H20V-84H-20Z','#163449');end()
p('M0 346L71 363L92 478L280 566L371 519L474 417L517 428L748 590L920 728L1335 447L1416 457L1641 402L1760 278V960H0Z','#0e4955')
ridge(690,132,113,'#092f42',14)
}
if(k===1){
for(let j=0;j<24;j++){let x=r()*1760,y=199+r()*131;group(x,y,.5+r());p('M-80 0Q-66 -13 -34 -9Q-11 -46 15 -18Q36 -24 46 -7L90 0Z','#fff8cc',.46);end()}
for(let [x,y,z,c] of [[278,238,.82,'#fc8152'],[539,201,.43,'#ffbd52'],[1043,244,.56,'#ec6454'],[1574,244,.85,'#ffb93f']]){group(x,y,z);p('M-8 48C-12 32 -46 14 -46 -16C-46 -74 46 -74 46 -16C46 14 12 32 8 48Z',c);p('M-3 48C-32 -20 -14 -58 0 -58C16 -58 28 -15 3 48Z','#fff1bd');box(-7,52,14,10,'#6f4634');end()}
ridge(316,42,108,'#77ab68');ridge(362,56,138,'#c3d766');ridge(428,93,174,'#548d46');ridge(526,117,122,'#275e3d');ridge(670,150,179,'#113e37')
for(let x of [31,389,429,879,910,1305,1334,1720]){let y=450+r()*210;box(x-3,y-88,6,93,'#293e2b');s+='<ellipse cx="'+x+'" cy="'+(y-98)+'" rx="17" ry="77" fill="#184f3a"/>'}
for(let j=0;j<950;j++)dot(r()*1760,650+r()*310,1+r()*3,j%2?'#ffcf59':'#fff7d8',.84)
}
if(k===2){
sun(221,269,80);birds(1002,225,.8);ridge(365,48,114,'#e36e41',6)
function mesa(x,y,z,c,a){group(x,y,z);p('M-184 240L-88 112L-61 89L-46 5L-32 0H40L52 25L63 111L82 116L156 240Z',c);p('M-46 5L-32 0H20L6 88L-17 97L-29 161L-111 205L-60 90Z',a);p('M25 14L33 5L43 127L21 180Z',a,.45);end()}
for(let v of [[53,242,1],[374,279,.65],[510,226,1.2],[646,184,.94],[739,254,.73],[944,289,.8],[1250,251,.66],[1520,212,1.28],[1675,260,.72]])mesa(...v,'#a23633','#dd5934')
ridge(393,54,124,'#81283a',6);ridge(484,84,132,'#581e36',3);ridge(630,108,92,'#321832')
for(let x of [31,402,464,844,906,1298,1362,1718]){group(x,496+r()*188,.63+r()*.51);s+='<path d="M0 0V-209M0 -90Q-42 -90 -42 -121V-153M0 -127Q36 -127 36 -150V-178" fill="none" stroke="#351832" stroke-width="15" stroke-linecap="round"/>';end()}
}
if(k===3){
sun(1015,236,48);birds(90,209,.8);birds(1500,257,.66)
for(let j=0;j<5;j++){let col=['#70979b','#507d83','#315e67','#1c4351','#0a2938'][j],y=279+j*67;ridge(y,62,126+j*27,col,4)
for(let x=0;x<1770;x+=5){let f=126+j*27,b=y+62*Math.sin(x/f+y)+23.56*Math.sin(x/f*2.58+f);group(x,b+8,.1+r()*(.15+j*j*.13));p('M0 -100L-9 -54L-5 -58L-15 -25L-9 -30L-21 10H21L9 -30L15 -25L5 -58L9 -54Z',col);end()}
if(j<4)box(0,y-80,1760,350,gradient('mist'+j,'#d6ebed00 #d6ebed99 #d6ebed00'))}
}
if(k===4){
box(0,390,1760,570,gradient('base','#efa7c4 #7362c8 #1b164f'))
for(let j=0;j<900;j++)dot(r()*1760,r()*370,r()**3*1.4+.3,'#fff',r()*.84)
group(217,253,1);dot(0,0,61,gradient('planet','#ffded7 #fa88b6 #912f95'));s+='<ellipse rx="108" ry="12" transform="rotate(-17)" fill="none" stroke="#ffdcab" stroke-width="5"/>';end()
for(let [x,y,z] of [[587,227,32],[1139,241,54],[1510,281,24]])dot(x,y,z,gradient('world'+x,'#e0f6ff #a2acff #6d52c9'))
for(let x of [405,833,1304,1712])p('M'+x+' 160l-118 91l114 -91Z','white',.74)
for(let j=0;j<6;j++){let c=['#ffd4df','#f5a6cb','#b78ce9','#9069d2','#504299','#2c2268'][j];let y=344+j*74;box(0,y,1760,500,c);for(let x=0;x<1820;x+=33)dot(x,y+Math.sin(x/97+j)*34,30+r()*47,c)}
}
return s+'</svg>'}
const scenes=folders.map((_,k)=>'data:image/svg+xml;base64,'+Buffer.from(landscape(k)).toString('base64'))
function card(option,i){let k=0;
let headlines=[['Track calories<br>and macros','Log the foods<br>you love','See your week<br>at a glance','Set your own<br>macro goals'],['Calories<br><i>at a glance.</i>','Your favorites,<br><i>ready to log.</i>','A week<br><i>in review.</i>','Goals that<br><i>fit your life.</i>'],['Track your<br>macros','Find foods<br>fast','Compare<br>daily calories','Choose<br>your goal']]
let url='../2.0 App Store Screenshots/iPhone/'+(false?'Dark':'Light')+'/'+files[i]+'.png',w=[334,270,280][k],y=[347,64,277][k],rot=k===1?[-6,5,-4,6][i]:0
let [a,b]=[[239,304],[94,146],[134,382],[252,315]][i],top=y+(a+b)*w/736-(b-a)*.54+[6,-1,2,-4][i]
return `<section class="v${k}" style="background:url('${scenes[option]}') -${i*440}px 0/1760px 956px"><h1>${headlines[k][i]}</h1>
<div class="phone" style="width:${w}px;top:${y}px;transform:translateX(-50%) rotate(${rot}deg)"><img src="${url}"><div class="island"></div></div>
${k===2?`<div class="zoom" style="top:${top}px;height:${(b-a)*1.08}px"><img src="${url}" style="top:${-a*1.08}px"></div>`:''}</section>`}
let css=`*{box-sizing:border-box}body{margin:0;display:flex;gap:14px;background:#e1e6ef}section{width:440px;height:956px;flex:none;position:relative;overflow:hidden}svg{position:absolute;inset:0}h1{position:absolute;top:58px;width:100%;margin:0;text-align:center;font:800 53px/1.02 -apple-system,BlinkMacSystemFont,sans-serif;letter-spacing:-2.5px;color:white}.phone{position:absolute;left:50%;border-radius:15% / 7%;box-shadow:0 0 0 7px #08090c,0 0 0 9px #75777b,0 0 0 10px #262932,0 23px 44px 3px #09112855}.phone img{width:100%;display:block;border-radius:inherit}.island{position:absolute;top:1.2%;left:36%;width:28%;height:3.8%;border-radius:90px;background:black}.c1 h1{font: bold 56px/.99 Georgia;letter-spacing:-3px;color:#173e32;top:47px}.c1 i{font-weight:400;color:#23684a}.c2 h1{color:#111f3c;top:48px;font-size:57px;letter-spacing:-3px}.zoom{position:absolute;overflow:hidden;width:398px;left:21px;border-radius:21px;box-shadow:0 16px 30px #0006,0 0 0 1.5px #ffffff85;background:#192b54}.zoom img{width:397.44px;position:absolute}.rings{position:absolute;width:800px;height:800px;left:-180px;top:260px;border-radius:100%;background:repeating-radial-gradient(circle,#fff0 0 22px,#ffffff65 23px 24px)}`
css+=".v0 h1{top:45px;text-shadow:0 3px 23px #14295155}.v1 h1{top:734px;font:bold 54px/1.02 Georgia;color:#fff3d7}.v1 i{font-weight:400;color:#ffd393}.v2 h1{top:44px;font-size:57px}.v2 .zoom{border:1px solid #d4fdff99}"
;(async()=>{let browser=await chromium.launch({channel:'chrome'});for(let k=0;k<5;k++){let folder=folders[k];fs.mkdirSync(folder,{recursive:true});let html='<meta charset="utf-8"><style>'+css+'</style>'+files.map((_,i)=>card(k,i)).join('');fs.writeFileSync('layout.html',html)
for(let scale of [1,3]){let page=await browser.newPage({viewport:{width:1802,height:956},deviceScaleFactor:scale});await page.goto('file://'+process.cwd()+'/layout.html');if(scale===1)await page.screenshot({path:folder+'.jpg',quality:94});else for(let i=0;i<4;i++)await page.locator('section').nth(i).screenshot({path:folder+'/'+(i+1)+'-'+files[i].slice(3)+'.png'});await page.close()}}
fs.unlinkSync('layout.html');await browser.close()})()
