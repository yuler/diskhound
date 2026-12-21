const concept = '用完整的概览窗口解释 Diskhound 能看到什么。'
window.ROWS = [{id:'home',no:'01',title:'官网首页',notes:['面向 Mac mini 和自托管 Runner 用户。','按 T 切换明暗，双击查看原尺寸。']}]
window.VARIANTS = [{
  name:'A · 居中 · 产品全景',concept,traits:['大标题','双按钮','完整仪表盘'],
  meta:'Web · 1120 px · 完整首页',screens:{home:renderSite}
}]

const paths = {
  globe:'M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0M2 12h20M12 2q-9 10 0 20 9-10 0-20',
  moon:'M21 14A9 9 0 0 1 10 3a9.5 9.5 0 1 0 11 11Z',
  sun:'M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0M12 1v2m0 18v2M1 12h2m18 0h2M4 4l2 2m12 12 2 2M4 20l2-2M18 6l2-2',
  play:'M6 3v18l14-9Z',demo:'M4 3l16 8-7 2-3 7Z M14 14l6 6',
  copy:'M8 8h13v13H8zM4 16H3V3h13v1',
  space:'M21 12a9 9 0 1 1-9-9v9zM16 2v6h6q-1-5-6-6Z',
  graph:'M2 17l7-8 5 5 8-10M16 4h6v6',
  folder:'M2 5h7l3 3h10v12H2z',
  bell:'M3 18h18l-2-4V9a7 7 0 0 0-14 0v5zM10 21q2 2 4 0',
  clean:'M6 4v16m-4-4h8M17 4v16m-4-12h8',
  cli:'M3 5l7 7-7 7m10 0h8',down:'M7 10l5 5 5-5'
}
const icon = key=>`<svg width="18" height="18" viewBox="0 0 24 24" fill="${key==='play'?'currentColor':'none'}" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[key]}"/></svg>`
const brand = '<strong class="brand"><img src="../../design/app-icon.png" width="36" alt="">Diskhound</strong>'
const chart = ()=>{
  const line='M0 28H30L36 34H60L68 30H82L90 46H109L113 42H134L144 56H163L171 52H182L190 65H216L221 74H243L252 78H266L273 43H292L301 50H316L320 46H332L338 58H356L361 67H373L378 63H392'
  return `<div class="trend"><b>可用空间趋势</b><small>24h　 7d　 30d</small>
    <svg viewBox="0 0 400 116" width="100%"><defs><linearGradient id="fade" x2="0" y2="1"><stop stop-color="currentColor" stop-opacity=".19"/><stop offset="1" stop-color="currentColor" stop-opacity="0"/></linearGradient></defs>
    <path d="M0 20H400M0 47H400M0 74H400M0 101H400" stroke="currentColor" opacity=".15" stroke-dasharray="3 4"/>
    <path d="${line}V110H0Z" fill="url(#fade)"/><path d="${line}" stroke="currentColor" stroke-width="2.3" fill="none"/><circle cx="392" cy="63" r="4" fill="currentColor"/></svg>
    <div class="times">昨天 <span>06:00</span>12:00<span>18:00</span>现在</div></div>`
}
const features = [
  ['space','真实可用空间','区分 APFS 可用空间和可清除空间。'],
  ['graph','容量趋势','回看 24 小时、7 天或 30 天的变化。'],
  ['folder','目录增长排行','找出过去一天增长最快的目录。'],
  ['bell','空间告警','用本地通知、命令或 Webhook 接收提醒。'],
  ['clean','清理方案','先看预计可释放的空间，再选择执行。'],
  ['cli','命令行工具','通过 SSH 查看状态、扫描目录和运行清理。']
]
function renderSite(){
  const notes = [concept,'演示与视频暂时占位，待 macOS 界面定稿后接入。','当前脚本需在仓库根目录执行，公开下载地址待定。']
  const pin = n=>`<span class="pin pin-r" data-note="${notes[n-1]}">${n}</span>`
  const action = `<div class="actions"><b>${icon('demo')}体验 macOS 演示</b><span>${icon('play')}观看视频</span>${pin(2)}</div>`
  const install = `<div class="install"><span>快速安装</span><div class="cmd"><i>$</i><span class="code">./macos/scripts/install.sh</span>${icon('copy')}</div>${pin(3)}</div>`
  const summary = `<div class="summary"><b>磁盘空间</b><div class="dial"><strong>42.6 GB</strong>实际可用</div><small>Macintosh HD</small></div>`
  const dirs = `<div class="dirs"><b>目录增长</b><small>过去 24 小时</small>${['DerivedData','Homebrew','Actions Runner'].map((d,k)=>`<div>${icon('folder')}${d}<i style="width:${[38,21,9][k]}%"></i>+${[8.4,4.6,2.1][k]} GB</div>`).join('')}</div>`
  const preview = `<div class="window"><div class="bar"><span>● ● ●</span>Diskhound</div><div class="dashboard">${summary}${chart()}${dirs}</div></div>`
  const intro = `<div class="intro"><div class="eyebrow">MACOS 14+　 /　 APP + CLI</div>
    <h1>随时掌握 Mac 磁盘余量</h1>
    <p>跟踪真实可用空间，找出增长最快的目录，在构建中断前收到提醒。</p>
    ${action}</div>`
  const qa = ['为什么可用空间和 Finder 显示的不同？','能监控自托管的 GitHub Runner 吗？','Diskhound 会自动删除文件吗？','历史数据保存在哪里？']
  const content = `<div class="site">
    <header>${brand}<nav>核心功能　　 常见问题　　 用户评价</nav><div>${icon('globe')}简体中文 ${icon('down')}<span class="day">${icon('sun')}</span><span class="night">${icon('moon')}</span></div></header>
    <section class="hero">${pin(1)}${intro}${preview}${install}</section>
    <section class="features"><h2>核心功能</h2><div class="grid">${features.map(([ic,t,s])=>`<article>${icon(ic)}<b>${t}</b><p>${s}</p></article>`).join('')}</div></section>
    <section class="qa"><h2>常见问题</h2><div>${qa.map(q=>`<div>${q}<span>＋</span></div>`).join('')}</div></section>
    <section class="quotes"><h2>用户评价</h2><div class="grid">${[1,2,3].map(n=>`<article><em>“</em><div class="lines"></div><small>头像与署名 · 待补充 0${n}</small></article>`).join('')}</div></section>
    <footer>${brand}<span>隐私政策　　　 GitHub ↗　　　 联系我们 ↗</span></footer></div>`
  return BOARD.frame('browser',content,{chrome:false})+`<ol class="note">${notes.map(n=>`<li>${n}</li>`).join('')}</ol>`
}
