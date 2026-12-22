const main = document.querySelector('main')
const modal = document.querySelector('dialog')
const paths = {
  search:'M16 16l5 5M18 10.5a7.5 7.5 0 1 1-15 0 7.5 7.5 0 0 1 15 0',
  copy:'M9 9h11v12H9zM5 15H3V3h11v2',
  scan:'M20 10a8 8 0 1 0-1 7M20 4v6h-6',
  history:'M3 11a9 9 0 1 1 2 7M3 5v6h6M12 7v6l3 2',
  settings:'M3 7h4m4 0h10M3 17h10m4 0h4M7 5h4v4H7zM13 15h4v4h-4z',
  clean:'m14 10 6-7m-9 5 6 6-5 7H2l5-10zM7 11l7 7M6 21l3-4',
  folder:'M2 7q0-2 2-2h5l3 3h8q2 0 2 2v8q0 2-2 2H4q-2 0-2-2zM2 11h20',
  close:'M6 6l12 12M18 6 6 18', right:'M9 6l6 6-6 6',down:'M6 9l6 6 6-6'
}
const icon = name => `<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${paths[name]}"/></svg>`
const dirs = [
  ['Runner Work',38.4,4.2,'~/actions-runner/_work'],
  ['Library Caches',14.8,1.1,'~/Library/Caches'],
  ['Xcode DerivedData',11.2,-.64,'~/Library/Developer/Xcode/DerivedData']
]
const recipes = [['Homebrew 缓存',3.6,1],['Xcode 构建产物',11.2,2],['Runner 临时文件',16.5,0]]
const periods=['24 小时','7 天','30 天']
const times=[['昨天 22:00','04:00','10:00','16:00','现在'],['7 天前','5 天前','3 天前','昨天','现在'],['30 天前','23 天前','15 天前','7 天前','现在']]
const events=[['清理 Homebrew 缓存，释放 2.1 GB','今天 16:15'],['可用空间骤降 5.4 GB','今天 10:08'],['清理 Runner 临时文件，释放 8.2 GB','昨天 19:20']]
const cleaned=new Set()
let range=0, expanded=-1, free=42.6, sampled='22:08'
let searching=false, query='', order=0, selectedDir=0
const prefs={warn:10,critical:5,auto:true,notify:true,menubar:true,interval:5,history:90,scan:30,cooldown:60}
const esc=value=>String(value).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;')
function trend(){
  const anchors=[
    [49,48,48.5,46,46.5,45,45,47,46,46.4,46,45.8,40.4,40.6,39,39.5,38.8,38.7,40.8,41.4,41,43.4,43,42.8,42.6],
    [58,55,57,52,48,49,46,41,38,44,46,45,49,42.6],
    [72,69,63,68,60,62,61,57,55,58,49,47,51,46,44,42.6]
  ][range]
  const count=(anchors.length-1)*6
  const values=Array.from({length:count},(_,i)=>{
    const j=Math.floor(i/6), t=i%6/6
    return anchors[j]+(anchors[j+1]-anchors[j])*t+Math.sin(i*1.71)*.24+Math.cos(i*.87)*.26
  }).concat(42.6,free)
  const step=Math.ceil((Math.max(...values)-Math.min(...values)+2)/6)*2
  const base=Math.floor(Math.min(...values))-1
  const points=values.map((v,i)=>[i*600/(values.length-1),144-(v-base)*48/step])
  const line='M'+points.join(' L')
  const plot=document.querySelector('.chart')
  plot.innerHTML=`<div class="plot"><svg viewBox="0 0 600 144" preserveAspectRatio="none">
    <defs><linearGradient id="fill" x2="0" y2="1"><stop stop-color="currentColor" stop-opacity=".12"/><stop offset="1" stop-color="currentColor" stop-opacity="0"/></linearGradient></defs>
    <path d="M0 0H600M0 48H600M0 96H600M0 144H600" stroke="var(--rule)" stroke-dasharray="4 4"/>
    <path d="${line}V144H0Z" fill="url(#fill)"/>
    <path class="trace" pathLength="1" d="${line}" fill="none" stroke="currentColor" stroke-width="2" vector-effect="non-scaling-stroke" stroke-linejoin="round"/>
    <circle cx="600" cy="${points.at(-1)[1]}" r="4.6" fill="currentColor" stroke="white" stroke-width="2"/>
    </svg><output hidden></output>
    <div class="time">${times[range].map(t=>'<span>'+t+'</span>').join('')}</div></div>
    ${[0,1,2,3].map(i=>`<label >${base+(3-i)*step}G</label>`).join('')}`
  const area=plot.firstChild, tip=area.querySelector('output')
  plot.querySelectorAll('label').forEach((l,i)=>l.style.top=i*area.firstChild.clientHeight/3+'px')
  let start
  const point=e=>Math.round(Math.max(0,Math.min(1,(e.clientX-area.getBoundingClientRect().left)/area.clientWidth))*(values.length-1))
  area.onpointerdown=e=>{
    start=point(e)
    area.setPointerCapture(e.pointerId)
  }
  area.onpointerup=e=>{
    const end=point(e)
    if(start===undefined||start===end)return
    const a=values[Math.min(start,end)],b=values[Math.max(start,end)]
    statusText('选中时段　'+a.toFixed(1)+' → '+b.toFixed(1)+' GB　·　变化 '+(b-a).toFixed(1)+' GB')
    start=undefined
  }
  area.title='拖动查看时段内的空间变化'
  area.onpointermove=e=>{
    const ratio=Math.min(1,Math.max(0,(e.clientX-area.getBoundingClientRect().left)/area.clientWidth))
    const idx=Math.round(ratio*(values.length-1))
    tip.hidden=false
    tip.style.left=ratio*100+'%'
    const hours=Math.round((1-ratio)*[24,168,720][range])
    tip.innerHTML=`<b style="transform:translateX(-${ratio*100}%)">${hours?hours+' 小时前':'现在'} · ${values[idx].toFixed(1)} GB</b>`
  }
  area.onpointerleave=()=>tip.hidden=true
}
function selectRange(i){
  statusText("上次扫描　"+sampled)
  range=i
  document.querySelectorAll('.range button').forEach((b,j)=>b.classList.toggle('active',i===j))
  trend()
}

function rows(){
  const list=dirs.map((d,i)=>i).filter(i=>[dirs[i][0],dirs[i][3]].join(' ').toLowerCase().includes(query.toLowerCase()))
  if(order)list.sort((a,b)=>dirs[b][order]-dirs[a][order])
  if(list.length&&!list.includes(selectedDir))selectedDir=list[0]
  document.querySelector('#rows').innerHTML=list.map(i=>{
    const [name,size,delta,path]=dirs[i]
    return `<button class="row" onclick="expandRow(${i})" aria-expanded="${expanded===i}">
      <span class="name">${icon('folder')}${esc(name)}</span>
      <div class="track"><div style="width:${size/40*100}%"></div></div>
      <span>${size.toFixed(1)} GB</span>
      <span class="flex" style="justify-content:flex-end">${delta>0?'+':''}${Number(delta.toFixed(2))} GB${icon(expanded===i?'down':'right')}</span>
    </button>${expanded===i?`<div class="detail between"><div>${esc(path)}<br><small>昨日 ${(size-delta).toFixed(2)} GB　·　当前 ${size.toFixed(1)} GB</small></div><button onclick="finder()">在 Finder 中显示 ↗</button></div>`:''}`
  }).join('')||'<p>没有匹配的目录</p>'
}
function expandRow(i){
  selectedDir=i
  expanded=expanded===i?-1:i
  rows()
}
function findDir(on=true){
  modal.close()
  searching=on
  expanded=-1
  query=''
  const box=document.querySelector('#find')
  box.hidden=!on
  box.querySelector('input').value=''
  rows()
  if(on)box.querySelector('input').focus()
}
function finder(){
  statusText('模拟在 Finder 中显示　'+dirs[selectedDir][3])
}
function statusText(text){document.querySelector('#status').textContent=text}
function render(){
  const ranges=`<div class="range">${periods.map((p,i)=>`<button class="${i===range?'active':''}" onclick="selectRange(${i})">${p}</button>`).join('')}</div>`
  const level=free<=prefs.critical?'紧急':free<=prefs.warn?'警告':'健康'
  main.innerHTML=`<header>
    <div class="flex"><span class="lights"></span><strong>Diskhound</strong></div>
    <div class="tools">
    <div class="group">
    <button title="最近活动" onclick="activity()">${icon('history')}</button>
    <button title="设置" onclick="settings()">${icon('settings')}</button>
    <button title="扫描" id="scan" onclick="scan(this)">${icon('scan')}<span class="scanText">扫描</span></button></div>
    <button class="primary" onclick="cleanup()">${icon('clean')}清理</button></div></header>
    <section>
    <div class="between hero"><div><h2>Macintosh HD　/　实际可用</h2>
    <div class="num"><b>${free.toFixed(1)}</b><span>GB</span></div></div>
    <div style="text-align:right">${ranges}<div class="sub" style="margin-top:12px">共 494 GB　·　可清除 18.4 GB</div></div></div>
    <div class="chart"></div>
    <article class="dirs"><div class="between"><div class="flex"><h2>监控目录</h2>
    <button class="tiny" title="查找目录" onclick="findDir(!searching)">${icon('search')}</button></div>
    <div class="flex"><button class="tiny" onclick="order=1;rows()">当前占用</button><button class="tiny" onclick="order=2;rows()">24 小时变化</button></div></div>
    <div id="find" class="flex" ${searching?'':'hidden'}><input type="search" placeholder="查找目录名称或路径" value="${esc(query)}" oninput="query=this.value;rows()"><button onclick="findDir(false)">完成</button></div>
    <div id="rows"></div></article>
    <footer><span id="status" role="status">上次扫描　${sampled}</span><button class="tiny" title="复制磁盘状态摘要" onclick="copySummary()">${level}　·　警告 ${prefs.warn} GB　/　紧急 ${prefs.critical} GB　${icon('copy')}</button></footer></section>`
  rows()
  trend()
}
function scan(btn){
  btn.disabled=true
  btn.firstChild.classList.add('spin')
  const status=document.querySelector('#status')
  status.textContent='正在扫描 '+dirs.length+' 个目录…'
  setTimeout(()=>{
    if(!btn.isConnected)return
    sampled=new Date().toTimeString().slice(0,5)
    status.textContent='扫描完成　'+sampled+'　·　'+dirs.length+' 个目录'
    btn.disabled=false
    btn.firstChild.classList.remove('spin')
    trend()
  },1100)
}
function show(title,content){
  modal.innerHTML=`<div class="between"><h2 id="heading">${title}</h2><button title="关闭" onclick="modal.close()">${icon('close')}</button></div>${content}`
  modal.scrollTop=0
  if(!modal.open)modal.showModal()
}
modal.onclick=e=>{
  if(e.target!==modal)return
  const r=modal.getBoundingClientRect()
  if(e.detail && (e.clientX<r.left||e.clientX>r.right||e.clientY<r.top||e.clientY>r.bottom)){
    modal.oncancel?.()
    modal.close()
  }
}

async function copySummary(){
  const text='Macintosh HD · 可用 '+free.toFixed(1)+' GB / 494 GB'
  try{await navigator.clipboard.writeText(text);statusText('已复制磁盘摘要')}
  catch{show('磁盘摘要','<p>'+text+'</p>')}
}
render()


