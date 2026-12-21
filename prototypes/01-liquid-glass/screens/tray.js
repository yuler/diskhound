/* Row 01: Menu Bar Tray — single clean column, switched live via theme bar */
(function () {
  const { ASSETS, DATA, icon, pin, headroomRing, dirList } = window.DH

  function menuBarStrip() {
    return `
      <div class="mac-menubar">
        <div class="mac-menubar-left">
          <span style="font-weight:700;"></span>
          <span>Finder</span>
          <span class="muted">File</span>
        </div>
        <div class="mac-menubar-right">
          <span class="muted">${icon('wifi', 'ico ico-sm')}</span>
          <span class="mb-item-active"><img class="mb-logo" src="${ASSETS.menubarIcon}" alt="" /><span>42.6G</span></span>
          <span class="muted tabular" style="font-size:11.5px;">22:08</span>
        </div>
      </div>`
  }

  window.SCREENS.tray = () => `
    <div class="dh-stage tray-stage">
      ${menuBarStrip()}
      <div class="tray-anchor">
        <div class="tray-popover">
          <div class="row-between">
            <div class="hstack" style="gap:8px;">
              <img class="app-logo" src="${ASSETS.appIcon}" alt="" />
              <span style="font-size:14px;font-weight:600;">Diskhound</span>
              <span class="dot-status anim-pulse"></span>
              <span class="muted" style="font-size:11px;">/</span>
            </div>
            ${pin(1, '顶部仅显示图标与等宽数字，避免数值跳动。', 'position:relative;top:0;left:0;', true)}
          </div>

          <div class="m-card" style="display:flex;align-items:center;gap:16px;padding:14px;">
            ${headroomRing(20.8, '42.6G', 'Free', 80)}
            <div class="vstack" style="flex:1;gap:6px;">
              <div class="row-between" style="font-size:11.5px;"><span class="muted">Purgeable</span><span class="mono">${DATA.purgeable}</span></div>
              <div class="row-between" style="font-size:11.5px;"><span class="muted">Used</span><span class="mono">79% · 494G</span></div>
              <div class="bar-track" style="margin:2px 0;"><div class="bar-fill" style="width:79%;"></div></div>
              <div class="row-between" style="font-size:10.5px;"><span class="muted">Redline</span><span class="mono"><span class="warn-fg">10G</span> / <span class="crit-fg">5G</span></span></div>
            </div>
          </div>

          <div class="vstack" style="gap:0;">
            <div class="row-between" style="margin-bottom:4px;">
              <span class="kicker">24h Growth</span>
              <span class="muted" style="font-size:10.5px;">${DATA.lastSample}</span>
            </div>
            ${dirList(3)}
          </div>

          <div class="row-between" style="padding-top:2px;">
            <span class="m-btn sm">${icon('refresh', 'ico ico-sm anim-spin')}Scan</span>
            <div class="hstack" style="gap:6px;">
              <span class="m-btn sm primary">${icon('arrowUpRight', 'ico ico-sm')}Home</span>
              <span class="m-btn sm" title="Quit">${icon('power', 'ico ico-sm')}</span>
            </div>
          </div>
        </div>
      </div>
    </div>
    <div class="note cell-note-list narrow">扁平按钮（无液态玻璃/模糊高光），点击上方 <strong>Vercel / Linear / Apple / Notion / Cursor / Grok</strong> 实时切换整套配色与圆角。</div>`
})()
