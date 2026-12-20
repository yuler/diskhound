/* Row 04: Settings — standard left-right sidebar layout (04a General, 04b Monitoring) */
(function () {
  const { icon, pin, windowShell } = window.DH

  function sidebar(activeId) {
    const groups = [
      {
        label: 'App',
        items: [
          { id: 'general', label: 'General', ico: 'sparkle' },
        ],
      },
      {
        label: 'Diskhound',
        items: [
          { id: 'monitoring', label: 'Monitoring', ico: 'sliders' },
          { id: 'directories', label: 'Directories', ico: 'folder' },
          { id: 'alerts', label: 'Alerts', ico: 'bell' },
          { id: 'config', label: 'Config', ico: 'file' },
        ],
      },
    ]

    return `
      <aside class="settings-sidebar">
        <div class="vstack" style="gap:14px;flex:1;">
          ${groups.map(g => `
            <div class="vstack" style="gap:2px;">
              <div class="settings-group-label">${g.label}</div>
              ${g.items.map(it => `
                <div class="settings-nav-item ${activeId === it.id ? 'active' : ''}">
                  ${icon(it.ico, 'ico ico-sm')}
                  <span>${it.label}</span>
                </div>`).join('')}
            </div>`).join('')}
        </div>
        <div class="settings-sidebar-foot">
          <span class="mono muted" style="font-size:10px;">config.toml · Auto-saved</span>
        </div>
      </aside>`
  }

  function generalPane() {
    return `
      <div class="settings-pane">
        <div class="row-between">
          <div>
            <h2 style="font-size:16px;font-weight:600;">General</h2>
            <div class="muted" style="font-size:11px;">Appearance, language, and macOS menu bar behavior.</div>
          </div>
          ${pin(1, '常规左右设置布局：左侧按 App / Diskhound 分组导航，右侧聚焦当前分组表单。', 'position:relative;top:0;left:0;', true)}
        </div>

        <div class="m-card" style="padding:12px 15px;">
          <div class="kicker" style="margin-bottom:4px;">Appearance</div>
          <div class="set-row">
            <div>
              <div style="font-weight:500;">Color Mode</div>
              <div class="muted" style="font-size:10.5px;">Follow macOS appearance or lock light/dark</div>
            </div>
            <div class="seg" style="padding:2px;">
              <span class="seg-item active" style="height:21px;padding:0 9px;font-size:11px;">System</span>
              <span class="seg-item" style="height:21px;padding:0 9px;font-size:11px;">Light</span>
              <span class="seg-item" style="height:21px;padding:0 9px;font-size:11px;">Dark</span>
            </div>
          </div>
          <div class="set-row">
            <div>
              <div style="font-weight:500;">Theme Palette</div>
              <div class="muted" style="font-size:10.5px;">Design token preset for surfaces &amp; accents</div>
            </div>
            <span class="select-pill">Linear · Graphite Indigo <span class="muted">▾</span></span>
          </div>
        </div>

        <div class="m-card" style="padding:12px 15px;">
          <div class="kicker" style="margin-bottom:4px;">Language &amp; Units</div>
          <div class="set-row">
            <div class="hstack" style="gap:7px;">
              <span class="muted">${icon('globe', 'ico ico-sm')}</span>
              <span>Interface Language</span>
            </div>
            <span class="select-pill">简体中文 <span class="muted">▾</span></span>
          </div>
          <div class="set-row">
            <span>Disk Capacity Units</span>
            <div class="seg" style="padding:2px;">
              <span class="seg-item active" style="height:21px;padding:0 9px;font-size:11px;">GB (1000)</span>
              <span class="seg-item" style="height:21px;padding:0 9px;font-size:11px;">GiB (1024)</span>
            </div>
          </div>
        </div>

        <div class="m-card" style="padding:12px 15px;">
          <div class="kicker" style="margin-bottom:4px;">System</div>
          <div class="set-row">
            <span>Launch Diskhound at Login</span>
            <span class="toggle on"></span>
          </div>
          <div class="set-row">
            <span>Show Remaining Space in Menu Bar</span>
            <span class="toggle on"></span>
          </div>
        </div>
      </div>`
  }

  function monitoringPane() {
    return `
      <div class="settings-pane">
        <div class="row-between">
          <div>
            <h2 style="font-size:16px;font-weight:600;">Monitoring</h2>
            <div class="muted" style="font-size:11px;">Headroom redlines, sampling cadence, and watched folders.</div>
          </div>
          ${pin(2, '业务配置归入 Diskhound 分组：阈值采样、监控目录与通知各自独立清晰。', 'position:relative;top:0;left:0;', true)}
        </div>

        <div class="m-card" style="padding:12px 15px;">
          <div class="kicker" style="margin-bottom:4px;">Thresholds &amp; Sampling</div>
          <div class="set-row">
            <span>Warn / Crit Redline</span>
            <div class="hstack"><span class="input-pill warn-fg">10 G</span><span class="input-pill crit-fg">5 G</span></div>
          </div>
          <div class="set-row">
            <span>Sample / Directory Scan</span>
            <div class="hstack"><span class="input-pill">60 s</span><span class="input-pill">600 s</span></div>
          </div>
          <div class="set-row">
            <span>Cooldown / History Keep</span>
            <div class="hstack"><span class="input-pill">30 m</span><span class="input-pill">90 d</span></div>
          </div>
        </div>

        <div class="m-card" style="padding:12px 15px;">
          <div class="row-between" style="margin-bottom:4px;">
            <span class="kicker">Watched Directories</span>
            <span class="m-btn sm">${icon('plus', 'ico ico-sm')}Add Folder</span>
          </div>
          <div class="set-row">
            <div><strong>Runner Work</strong><div class="mono muted" style="font-size:10px;">~/actions-runner/_work</div></div>
            <span class="muted">${icon('trash', 'ico ico-sm')}</span>
          </div>
          <div class="set-row">
            <div><strong>Library Caches</strong><div class="mono muted" style="font-size:10px;">~/Library/Caches</div></div>
            <span class="muted">${icon('trash', 'ico ico-sm')}</span>
          </div>
        </div>

        <div class="row-between" style="margin-top:auto;">
          <span class="mono muted" style="font-size:10.5px;">~/.config/diskhound/config.toml</span>
          <div class="hstack" style="gap:7px;">
            <span class="m-btn sm">${icon('folder', 'ico ico-sm')}Open Config</span>
            <span class="m-btn sm primary">${icon('check', 'ico ico-sm')}Save</span>
          </div>
        </div>
      </div>`
  }

  window.SCREENS['settings-general'] = () => windowShell('settings', `<div class="settings-shell">${sidebar('general')}${generalPane()}</div>`) +
    `<div class="note cell-note-list">设置页（General）：左侧分组导航 + 右侧外观主题、语言与系统启动项。</div>`

  window.SCREENS['settings-monitoring'] = () => windowShell('settings', `<div class="settings-shell">${sidebar('monitoring')}${monitoringPane()}</div>`) +
    `<div class="note cell-note-list">设置页（Monitoring）：阈值红线、采样频率与监控目录配置，与 config.toml 双向同步。</div>`
})()
