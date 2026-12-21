/* Row 02: Home Dashboard — 2-column Bento layout (left headroom summary, right trajectory + watched dirs) */
(function () {
  const { DATA, pin, headroomRing, trajectoryChart, dirList, windowShell } = window.DH

  function rangeSwitcher() {
    return `<div class="seg" style="padding:2px;">
      <span class="seg-item active" style="height:21px;padding:0 9px;font-size:11px;">24h</span>
      <span class="seg-item" style="height:21px;padding:0 9px;font-size:11px;">7d</span>
      <span class="seg-item" style="height:21px;padding:0 9px;font-size:11px;">30d</span>
    </div>`
  }

  window.SCREENS.home = () => {
    const body = `
      <div class="home-bento">
        <div class="m-card home-summary">
          <div class="row-between">
            <div class="hstack" style="gap:7px;">
              <span class="dot-status anim-pulse"></span>
              <h2 style="font-size:15px;font-weight:600;letter-spacing:-0.015em;">Disk Headroom</h2>
            </div>
            ${pin(1, '左窄右宽两栏 Bento：摘要环与核心指标收束在左栏，消除横向拉伸感。', 'position:relative;top:0;left:0;', false)}
          </div>

          <div class="home-ring-stage">
            ${headroomRing(20.8, '42.6G', 'Hard Free', 108)}
            <div class="muted" style="font-size:11px;margin-top:8px;">Healthy · Volume <span class="mono">${DATA.volume}</span></div>
          </div>

          <div class="vstack" style="gap:6px;">
            <div class="row-between" style="font-size:11px;">
              <span class="muted">Used Capacity</span>
              <span class="tabular" style="font-weight:600;">79.2% <span class="muted" style="font-weight:400;">of 494G</span></span>
            </div>
            <div class="bar-track"><div class="bar-fill" style="width:79.2%;"></div></div>
          </div>

          <div class="home-kv-list">
            <div class="home-kv">
              <span class="kicker">Purgeable</span>
              <span class="tabular" style="font-size:12.5px;font-weight:600;">${DATA.purgeable}</span>
            </div>
            <div class="home-kv">
              <span class="kicker">Redline</span>
              <span class="tabular" style="font-size:12.5px;font-weight:600;"><span class="warn-fg">10G</span> <span class="muted">/</span> <span class="crit-fg">5G</span></span>
            </div>
            <div class="home-kv">
              <span class="kicker">Last Sample</span>
              <span class="mono muted" style="font-size:11.5px;">${DATA.lastSample}</span>
            </div>
          </div>
        </div>

        <div class="home-right">
          <div class="m-card" style="display:flex;flex-direction:column;gap:8px;padding:14px 16px;">
            <div class="row-between">
              <div class="hstack" style="gap:8px;">
                <span style="font-size:13px;font-weight:600;">Trajectory</span>
                ${pin(2, '右栏趋势图比例更紧凑，Warn/Crit 虚线与时间轴一目了然。', 'position:relative;top:0;left:0;', true)}
              </div>
              ${rangeSwitcher()}
            </div>
            ${trajectoryChart(488, 152)}
          </div>

          <div class="m-card" style="padding:13px 16px;flex:1;min-height:0;display:flex;flex-direction:column;">
            <div class="row-between" style="margin-bottom:4px;">
              <span style="font-size:13px;font-weight:600;">Watched Directories</span>
              <span class="muted" style="font-size:11px;">Top 3 · 24h growth</span>
            </div>
            ${dirList(3)}
          </div>
        </div>
      </div>`

    return windowShell('home', body) +
      `<div class="note cell-note-list">两栏 Bento 主页：左栏集中呈现磁盘余量环与关键指标，右栏上下承接趋势图与 Top 3 目录。</div>`
  }
})()
