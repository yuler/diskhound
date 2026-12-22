function ring() {
  const used = 1-state.free/494
  return `<div class="gauge"><svg viewBox="0 0 120 120">
    <circle cx="60" cy="60" r="54"/>
    <circle cx="60" cy="60" r="54" pathLength="100" stroke-dasharray="${used*100} 100"/>
    </svg><div><b>${sizeInUnit(state.free).toFixed(1)}<small>${state.binary?'Gi':'G'}</small></b><span>可用空间</span></div></div>`
}
function capacity() {
  const used = (100-state.free/494*100).toFixed(1)
  return `<div class="capacity">
    ${pair('已用',used+'% · '+sizeInUnit(494).toFixed(0)+(state.binary?' GiB':' GB'))}<div class="meter"><i style="width:${used}%"></i></div>
    ${pair('可清除',capacityText(18.4))}
    ${pair('警告 / 严重',`<em>${state.warn}G</em> / <em>${state.critical}G</em>`)}
    </div>`
}
function directories() {
  return `<div class="folders">${state.dirs.toSorted((a,b)=>b.growth-a.growth).slice(0,3).map(({name,size,growth})=>
    `<div>${icon('folder')}<strong data-user>${esc(name)}</strong><span>${capacityText(size)}</span><b>+${capacityText(growth)}</b></div>`
  ).join('') || '<p>可以在设置中添加监控目录</p>'}</div>`
}
function chart(id) {
  const [start,mid,...data] = {
    '24h':['昨天 22:08','10:08',55,54,54,50,51,50,50,48,49,47,46,47,45,46,42,41,43],
    '7d':['7 天前','3 天前',59,53,47,52,49,55,48,51,47,46,44,45],
    '30d':['30 天前','15 天前',42,52,58,59,53,46,51,58,56,48,52,50,44,50,48,46]
  }[state.period]
  data.push(state.free)
  const points=data.map((v,i)=>[i*344/(data.length-1)+5,106-sizeInUnit(v)*1.6])
  const line='M'+points.join(' L')
  return `<svg class="plot" viewBox="0 0 388 113" aria-label="可用空间趋势">
    <defs><linearGradient id="fade${id}" x1="0" x2="0" y1="0" y2="1">
      <stop stop-color="currentColor" stop-opacity=".15"/><stop offset="1" stop-color="currentColor" stop-opacity="0"/>
    </linearGradient></defs>
    ${[60,40,20].map(v=>`<path d="M5 ${106-v*1.6}h344" stroke="var(--edge)"/>
      <text x="358" y="${110-v*1.6}">${v}${state.binary?'Gi':'G'}</text>`).join('')}
    <path d="${line}V107H5Z" fill="url(#fade${id})"/>
    <path class="trace" d="${line}" pathLength="1" fill="none" stroke="currentColor" stroke-width="2" stroke-linejoin="round"/>
    <circle cx="349" cy="${points.at(-1)[1]}" r="4" fill="currentColor"/>
    </svg><div class="axis"><span>${start}</span><span>${mid}</span><span>现在</span></div>`
}
SCREENS.home = (scanning=false) => shell('home',`
  <div class="home">
    <section class="summary">
      <h2><i class="pulse"></i>磁盘余量</h2>
      ${ring()}<p>Macintosh HD　/</p>
      ${capacity()}${pair('上次采样',state.time)}
    </section>
    <section class="history">
      <div class="pair"><h2>可用空间${pin(1,'切换时间只影响趋势图')}</h2>
      ${seg({'24h':'24h','7d':'7d','30d':'30d'},state.period,'period')}</div>
      ${chart(scanning?1:0)}
    </section>
    <section class="watch">
      <div class="pair"><h2>监控目录${pin(2,'只读前三项，在设置里管理目录')}</h2><span>24 小时增长</span></div>
      ${directories()}
    </section>
  </div>`, '1　趋势图只切换时间范围。　　2　目录始终按过去 24 小时的增长排序。',scanning)
SCREENS.scanning = () => SCREENS.home(true)
