/* Shared helpers + live 6-preset color theme switcher (Apple · Linear · Vercel · Notion · Cursor · Grok). */
(function () {
  window.SCREENS = window.SCREENS || {}

  const THEME_LIST = [
    { id: 'vercel', label: 'Vercel', dot: '#171717', desc: '纯黑白 hairline 极简，对比锐利' },
    { id: 'linear', label: 'Linear', dot: '#5e6ad2', desc: '冷静石墨灰 + 克制靛蓝主操作色' },
    { id: 'apple',  label: 'Apple',  dot: '#007aff', desc: 'macOS 系统灰 + 经典蓝强调色' },
    { id: 'notion', label: 'Notion', dot: '#37352f', desc: '暖米纸白 + 温润炭墨色' },
    { id: 'cursor', label: 'Cursor', dot: '#334155', desc: '编辑器冷深灰 + 钢蓝数据线条' },
    { id: 'grok',   label: 'Grok',   dot: '#09090b', desc: '高对比黑曜石 / 银灰极简胶囊' },
  ]

  function applyTheme(id) {
    const valid = THEME_LIST.some(t => t.id === id) ? id : 'vercel'
    document.body.dataset.theme = valid
    try { localStorage.setItem('dh-proto-theme', valid) } catch {}
    const url = new URL(location.href)
    url.searchParams.set('theme', valid)
    history.replaceState(null, '', url.toString())
    document.querySelectorAll('.theme-btn').forEach(btn => {
      const on = btn.dataset.themeId === valid
      btn.classList.toggle('active', on)
      btn.setAttribute('aria-pressed', on ? 'true' : 'false')
    })
  }

  function mountThemeBar() {
    if (document.getElementById('theme-bar')) return
    const bar = document.createElement('div')
    bar.id = 'theme-bar'
    bar.className = 'theme-bar'
    bar.setAttribute('role', 'group')
    bar.setAttribute('aria-label', 'Color theme presets')
    bar.innerHTML = THEME_LIST.map(t =>
      `<button type="button" class="theme-btn" data-theme-id="${t.id}" title="${t.desc}">` +
      `<span class="theme-dot" style="background:${t.dot};"></span>${t.label}</button>`
    ).join('')
    bar.addEventListener('click', (e) => {
      const btn = e.target.closest('.theme-btn')
      if (btn) applyTheme(btn.dataset.themeId)
    })
    document.body.appendChild(bar)

    const param = new URL(location.href).searchParams.get('theme')
    let saved = null
    try { saved = localStorage.getItem('dh-proto-theme') } catch {}
    applyTheme(param || saved || 'linear')
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', mountThemeBar)
  } else {
    mountThemeBar()
  }

  const ICONS = {
    drive: '<rect x="3" y="7" width="18" height="10" rx="3"/><line x1="7" y1="12" x2="7.01" y2="12"/><line x1="11" y1="12" x2="17" y2="12"/>',
    refresh: '<path d="M20 11a8 8 0 1 0 2 5.3"/><path d="M20 5v6h-6"/>',
    copy: '<rect x="9" y="9" width="11" height="11" rx="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/>',
    play: '<polygon points="7,5 19,12 7,19"/>',
    folder: '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
    bell: '<path d="M6 16v-5a6 6 0 1 1 12 0v5l2 2H4z"/><path d="M10 20a2 2 0 0 0 4 0"/>',
    arrowUpRight: '<line x1="7" y1="17" x2="17" y2="7"/><polyline points="8 7 17 7 17 16"/>',
    power: '<path d="M12 3v8"/><path d="M6.4 7.6a7.5 7.5 0 1 0 11.2 0"/>',
    trash: '<path d="M4 7h16"/><path d="M9 7V4h6v3"/><path d="M6 7l1 13h10l1-13"/>',
    check: '<polyline points="5 12 10 17 19 7"/>',
    plus: '<line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/>',
    wifi: '<path d="M2 8.8a15 15 0 0 1 20 0"/><path d="M5.5 12.5a10 10 0 0 1 13 0"/><path d="M9 16a5 5 0 0 1 6 0"/><circle cx="12" cy="19" r="1"/>',
    layers: '<polygon points="12 2 2 7 12 12 22 7 12 2"/><polyline points="2 17 12 22 22 17"/><polyline points="2 12 12 17 22 12"/>',
    cpu: '<rect x="5" y="5" width="14" height="14" rx="2"/><rect x="9" y="9" width="6" height="6"/><line x1="9" y1="2" x2="9" y2="5"/><line x1="15" y1="2" x2="15" y2="5"/><line x1="9" y1="19" x2="9" y2="22"/><line x1="15" y1="19" x2="15" y2="22"/>',
    edit: '<path d="M12 20h9"/><path d="M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4z"/>',
    sliders: '<line x1="4" y1="21" x2="4" y2="14"/><line x1="4" y1="10" x2="4" y2="3"/><line x1="12" y1="21" x2="12" y2="12"/><line x1="12" y1="8" x2="12" y2="3"/><line x1="20" y1="21" x2="20" y2="16"/><line x1="20" y1="12" x2="20" y2="3"/><line x1="2" y1="14" x2="6" y2="14"/><line x1="10" y1="8" x2="14" y2="8"/><line x1="18" y1="16" x2="22" y2="16"/>',
    globe: '<circle cx="12" cy="12" r="9"/><line x1="3" y1="12" x2="21" y2="12"/><path d="M12 3a14 14 0 0 1 0 18"/><path d="M12 3a14 14 0 0 0 0 18"/>',
    file: '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="8" y1="13" x2="16" y2="13"/><line x1="8" y1="17" x2="13" y2="17"/>',
    sparkle: '<circle cx="12" cy="12" r="3"/><path d="M12 2v3"/><path d="M12 19v3"/><path d="M4.93 4.93l2.12 2.12"/><path d="M16.95 16.95l2.12 2.12"/><path d="M2 12h3"/><path d="M19 12h3"/><path d="M4.93 19.07l2.12-2.12"/><path d="M16.95 7.05l2.12-2.12"/>',
  }

  function icon(name, cls = 'ico') {
    const body = ICONS[name] || ICONS.drive
    return `<svg class="${cls}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${body}</svg>`
  }

  const DATA = {
    volume: '/',
    hardAvailable: '42.6 GB',
    purgeable: '18.4 GB',
    usedPct: 79.2,
    total: '494 GB',
    lastSample: '22:08:14',
    dirs: [
      { label: 'Runner Work', size: '38.4 GB', delta: '+4.2G', trend: 'up', ico: 'cpu' },
      { label: 'Library Caches', size: '14.8 GB', delta: '+1.1G', trend: 'up', ico: 'layers' },
      { label: 'Xcode DerivedData', size: '11.2 GB', delta: '-640M', trend: 'flat', ico: 'folder' },
    ],
    recipes: [
      { id: 'homebrew-cache', name: 'Homebrew Cache', risk: 'safe', custom: false, est: '3.6 GB', desc: '清理旧版本下载缓存与 bottle 残留。', cmd: 'brew cleanup --prune=all -s' },
      { id: 'xcode-derived', name: 'Xcode DerivedData', risk: 'safe', custom: false, est: '11.2 GB', desc: '清理可重新编译生成的 Xcode 索引与产物。', cmd: 'rm -rf ~/Library/Developer/Xcode/DerivedData/*' },
      { id: 'runner-temp', name: 'Runner _work Temp', risk: 'moderate', custom: false, est: '16.5 GB', desc: '移除超过 7 天的 GitHub Actions 构建临时目录。', cmd: 'find ~/actions-runner/_work -maxdepth 2 -mtime +7 -exec rm -rf {} +' },
      { id: 'pnpm-store', name: 'pnpm Store Prune', risk: 'safe', custom: true, est: '2.8 GB', desc: '自定义剧本：清理未被引用的 pnpm 全局缓存包。', cmd: 'pnpm store prune' },
    ],
  }

  function pin(n, note, style = 'position:relative;top:0;left:0;', right = false) {
    const escaped = String(note).replace(/"/g, '&quot;')
    return `<button class="pin ${right ? 'pin-r' : ''}" type="button" style="${style}" data-note="${escaped}">${n}</button>`
  }

  function trafficLights() {
    return `<div class="traffic-lights"><span class="tl"></span><span class="tl"></span><span class="tl"></span></div>`
  }

  function headroomRing(pct = 20.8, value = '42.6G', sub = 'Free', size = 84) {
    const r = 36
    const c = 2 * Math.PI * r
    const usedRatio = Math.max(0.12, Math.min(0.92, 1 - pct / 100))
    const target = Math.round(c * (1 - usedRatio))
    return `
      <div class="ring-wrap" style="width:${size}px;height:${size}px;">
        <svg viewBox="0 0 88 88" style="width:${size}px;height:${size}px;">
          <circle cx="44" cy="44" r="${r}" fill="none" stroke="var(--track)" stroke-width="6.5"/>
          <circle cx="44" cy="44" r="${r}" fill="none" stroke="var(--fill)" stroke-width="6.5"
            stroke-linecap="round" stroke-dasharray="${c.toFixed(1)}" stroke-dashoffset="${target}"/>
        </svg>
        <div class="ring-center">
          <div class="tabular" style="font-size:${size > 80 ? 16 : 14}px;font-weight:700;line-height:1.1;">${value}</div>
          <div class="muted" style="font-size:9px;margin-top:2px;">${sub}</div>
        </div>
      </div>`
  }

  function trajectoryChart(w = 760, h = 114) {
    const padL = 30
    const padR = 12
    const padT = 14
    const padB = 22
    const iw = w - padL - padR
    const ih = h - padT - padB
    const pts = [54, 52, 50, 48, 49, 46, 44, 43, 45, 42.6, 41.8, 42.6]
    const maxY = 64
    const toX = i => (padL + (i / (pts.length - 1)) * iw).toFixed(1)
    const toY = v => (padT + (1 - v / maxY) * ih).toFixed(1)
    const lineD = pts.map((v, i) => `${i === 0 ? 'M' : 'L'}${toX(i)},${toY(v)}`).join(' ')
    const areaD = `${lineD} L${toX(pts.length - 1)},${(padT + ih).toFixed(1)} L${padL},${(padT + ih).toFixed(1)} Z`
    const warnY = toY(10)
    const critY = toY(5)
    const lastX = toX(pts.length - 1)
    const lastY = toY(pts[pts.length - 1])

    return `
      <div class="chart-box">
        <svg viewBox="0 0 ${w} ${h}" role="img" aria-label="Headroom trajectory chart">
          <line x1="${padL}" y1="${padT}" x2="${w - padR}" y2="${padT}" stroke="var(--line)" stroke-width="0.7"/>
          <line x1="${padL}" y1="${toY(32)}" x2="${w - padR}" y2="${toY(32)}" stroke="var(--line)" stroke-width="0.7"/>
          <line x1="${padL}" y1="${warnY}" x2="${w - padR}" y2="${warnY}" stroke="var(--warn)" stroke-width="0.9" stroke-dasharray="3 4"/>
          <text x="${w - padR}" y="${warnY - 4}" text-anchor="end" fill="var(--warn)" font-size="9" font-weight="600">Warn 10G</text>
          <line x1="${padL}" y1="${critY}" x2="${w - padR}" y2="${critY}" stroke="var(--crit)" stroke-width="0.9" stroke-dasharray="3 4"/>
          <path d="${areaD}" fill="var(--chart-fill)"/>
          <path class="anim-line" d="${lineD}" fill="none" stroke="var(--chart-stroke)" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>
          <circle cx="${lastX}" cy="${lastY}" r="3.5" fill="var(--chart-stroke)"/>
          <text x="${padL - 5}" y="${padT + 4}" text-anchor="end" fill="var(--dim)" font-size="9">64G</text>
          <text x="${padL - 5}" y="${Number(toY(32)) + 3}" text-anchor="end" fill="var(--dim)" font-size="9">32G</text>
          <text x="${padL - 5}" y="${padT + ih}" text-anchor="end" fill="var(--dim)" font-size="9">0</text>
          <text x="${padL}" y="${h - 4}" fill="var(--dim)" font-size="9">-24h</text>
          <text x="${padL + iw / 2}" y="${h - 4}" text-anchor="middle" fill="var(--dim)" font-size="9">-12h</text>
          <text x="${w - padR}" y="${h - 4}" text-anchor="end" fill="var(--dim)" font-size="9">Now</text>
        </svg>
      </div>`
  }

  function dirList(limit = 3) {
    return DATA.dirs.slice(0, limit).map(d => `
      <div class="dir-row">
        <div class="hstack" style="gap:9px;min-width:0;">
          <span class="muted">${icon(d.ico, 'ico ico-sm')}</span>
          <span class="dir-name">${d.label}</span>
        </div>
        <div class="hstack" style="gap:8px;flex-shrink:0;">
          <span class="mono" style="font-size:11.5px;color:var(--fg);">${d.size}</span>
          <span class="delta-tag ${d.trend}">${d.delta}</span>
        </div>
      </div>`).join('')
  }

  function segTabs(active) {
    const items = [
      { id: 'home', label: 'Home' },
      { id: 'cleanups', label: 'Cleanups' },
      { id: 'settings', label: 'Settings' },
    ]
    return `<div class="seg">
      ${items.map(it => `<span class="seg-item ${active === it.id ? 'active' : ''}">${it.label}</span>`).join('')}
    </div>`
  }

  const ASSETS = {
    appIcon: '../../design/app-icon.png',
    menubarIcon: '../../design/menubar-template.png',
  }

  function windowShell(activeTab, bodyHtml) {
    return `
      <div class="dh-stage">
        <div class="mac-win">
          <div class="win-chrome">
            <div class="hstack" style="gap:12px;">
              ${trafficLights()}
              <span class="brand-chip"><img class="app-logo" src="${ASSETS.appIcon}" alt="" />Diskhound</span>
            </div>
            ${segTabs(activeTab)}
            <span class="m-btn sm">${icon('refresh', 'ico ico-sm anim-spin')}Scan</span>
          </div>
          <div class="win-body">${bodyHtml}</div>
        </div>
      </div>`
  }

  window.DH = {
    THEME_LIST,
    ASSETS,
    DATA,
    icon,
    pin,
    trafficLights,
    headroomRing,
    trajectoryChart,
    dirList,
    windowShell,
  }
})()
