const ICONS = {
  refresh: '<path d="M20 11a8 8 0 1 0 2 5.3"/><path d="M20 5v6h-6"/>',
  folder: '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
  bell: '<path d="M6 16v-5a6 6 0 1 1 12 0v5l2 2H4z"/><path d="M10 20a2 2 0 0 0 4 0"/>',
  arrowUpRight: '<line x1="7" y1="17" x2="17" y2="7"/><polyline points="8 7 17 7 17 16"/>',
  power: '<path d="M12 3v8"/><path d="M6.4 7.6a7.5 7.5 0 1 0 11.2 0"/>',
  check: '<polyline points="5 12 10 17 19 7"/>',
  plus: '<line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/>',
  sliders: '<line x1="4" y1="21" x2="4" y2="14"/><line x1="4" y1="10" x2="4" y2="3"/><line x1="12" y1="21" x2="12" y2="12"/><line x1="12" y1="8" x2="12" y2="3"/><line x1="20" y1="21" x2="20" y2="16"/><line x1="20" y1="12" x2="20" y2="3"/><line x1="2" y1="14" x2="6" y2="14"/><line x1="10" y1="8" x2="14" y2="8"/><line x1="18" y1="16" x2="22" y2="16"/>',
  file: '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="8" y1="13" x2="16" y2="13"/><line x1="8" y1="17" x2="13" y2="17"/>',
  sparkle: '<circle cx="12" cy="12" r="3"/><path d="M12 2v3"/><path d="M12 19v3"/><path d="M4.93 4.93l2.12 2.12"/><path d="M16.95 16.95l2.12 2.12"/><path d="M2 12h3"/><path d="M19 12h3"/><path d="M4.93 19.07l2.12-2.12"/><path d="M16.95 7.05l2.12-2.12"/>',
}

function icon(name, cls = 'ico') {
  const body = ICONS[name] || ICONS.folder
  return `<svg class="${cls}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${body}</svg>`
}

window.SCREENS = {}
const brand = '<img src="../../website/public/favicon-32x32.png" alt="">'
const tabs = {home:'主页', cleanups:'清理', settings:'设置'}
const state = {
  period:'24h', free:42.6, time:'22:08:14',
  dirs:[
    {name:'下载',path:'~/Downloads',size:18.4,growth:4.2},
    {name:'废纸篓',path:'~/.Trash',size:6.3,growth:1.1},
    {name:'桌面',path:'~/Desktop',size:3.1,growth:0.6},
    {name:'影片',path:'~/Movies',size:24.8,growth:0.2}
  ],
  binary:0, english:0, cooldown:30, retention:90, dock:true,
  login:false, metric:true, notify:true, warn:10, critical:5, sample:60, interval:10,

}
const esc = s => String(s).replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('"','&quot;')
function btn(action,text,cls='',title='') {
  return `<button class="${cls}" data-act-dh="${action}" ${title?'aria-label="'+title+'" title="'+title+'"':''}>${text}</button>`
}
function pin(n,text) {
  return `<span class="pin pin-r" data-note="${text}">${n}</span>`
}
function seg(items, active, action) {
  return `<div class="switcher">${Object.entries(items).map(([k,v])=>
    btn(action+':'+k,v,active===k?'current':'')).join('')}</div>`
}
const pair = (a,b) => `<div class="pair"><span>${a}</span><span>${b}</span></div>`
const scan = (scanning=false) => btn('scan',icon('refresh')+(scanning?'扫描中':'扫描'),'scan')
function shell(tab,body,caption='',scanning=false) {
  const chrome = `<header><div class="brand"><i></i><i></i><i></i>${brand}Diskhound</div>
    ${seg(tabs,tab,'tab')}${scan(scanning)}</header>`
  const html = `<div class="dh window${scanning?' scanning':''}">${chrome}<div class="pane">${body}</div></div>`
  return BOARD.frame('desktop',html,{chrome:false}) +
    (caption?`<div class="note dh-caption">${caption}</div>`:'')
}

// Fixture values and alert thresholds are stored in decimal GB.
function sizeInUnit(gb) {
  return state.binary ? gb * 1e9 / (1024 ** 3) : gb
}
function capacityText(gb,compact=false) {
  const value=sizeInUnit(gb)
  const unit=state.binary?'GiB':'GB'
  return value.toFixed(1)+(compact?unit.slice(0,-1):' '+unit)
}
