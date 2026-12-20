/* Row 03: Cleanup Playbooks (03a Compact List, 03b Result Sheet, 03c Custom Playbook Editor) */
(function () {
  const { DATA, icon, pin, windowShell } = window.DH

  function recipeCards() {
    return DATA.recipes.map((r, idx) => `
      <div class="m-card recipe-card">
        <div class="row-between">
          <div class="hstack" style="gap:6px;min-width:0;">
            <span style="font-size:13px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">${r.name}</span>
            <span class="risk-tag ${r.risk}">${r.risk}</span>
            ${r.custom ? '<span class="custom-tag">custom</span>' : ''}
          </div>
          <div class="hstack" style="gap:6px;flex-shrink:0;">
            <span class="mono recipe-est">${r.est}</span>
            ${idx === 0 ? pin(1, '改为双列紧凑 Grid 卡片：避免单行横向过长，同时容纳内置与自定义剧本。', 'position:relative;top:0;left:0;', true) : ''}
          </div>
        </div>
        <div class="muted recipe-desc">${r.desc}</div>
        <div class="cmd-inline code">${r.cmd}</div>
        <div class="row-between" style="margin-top:2px;">
          <div class="hstack" style="gap:5px;">
            <span class="m-btn sm icon-only" title="Edit">${icon('edit', 'ico ico-sm')}</span>
            <span class="m-btn sm icon-only" title="Copy">${icon('copy', 'ico ico-sm')}</span>
          </div>
          <span class="m-btn sm primary">${icon('play', 'ico ico-sm')}Run</span>
        </div>
      </div>`).join('')
  }

  function idleContent() {
    return `
      <div class="row-between">
        <div>
          <h2 style="font-size:17px;font-weight:600;">Cleanup Playbooks</h2>
          <div class="muted" style="font-size:11px;">4 playbooks (3 built-in · 1 custom) · <span class="mono code">~/.config/diskhound/recipes.toml</span></div>
        </div>
        <div class="hstack" style="gap:6px;">
          <span class="m-btn sm">${icon('refresh', 'ico ico-sm')}Refresh</span>
          <span class="m-btn sm">${icon('folder', 'ico ico-sm')}Open TOML</span>
          <span class="m-btn sm primary">${icon('plus', 'ico ico-sm')}New Playbook</span>
        </div>
      </div>
      <div class="recipe-grid">${recipeCards()}</div>
      <div class="row-between muted" style="font-size:11px;padding:0 2px;margin-top:auto;">
        <span>Total reclaimable estimate: <strong style="color:var(--fg);" class="mono">34.1 GB</strong></span>
        <span>Click edit on any playbook to customize command or probe</span>
      </div>`
  }

  function confirmOverlay() {
    return `
      <div class="sheet-overlay">
        <div class="sheet-modal">
          <div class="row-between">
            <div class="hstack" style="gap:9px;">
              ${icon('check', 'ico')}
              <div>
                <div style="font-size:14px;font-weight:600;">Homebrew Cache · Completed</div>
                <div class="muted" style="font-size:11px;">Exit 0 · Took 4.2s</div>
              </div>
            </div>
            <div class="hstack" style="gap:7px;">
              <span class="delta-tag">FREED +3.6 GB</span>
              ${pin(2, '清晰实底弹层，突出释放空间与日志输出。', 'position:relative;top:0;left:0;', true)}
            </div>
          </div>
          <div class="log-box code">$ brew cleanup --prune=all -s
Removing: ~/Library/Caches/Homebrew/downloads/llvm--19.1.7... (1.8GB)
Removing: ~/Library/Caches/Homebrew/downloads/swiftlint--0.58... (420MB)
==&gt; This operation has freed approximately 3.6GB of disk space.</div>
          <div class="row-between">
            <span class="muted" style="font-size:11px;">Hard Available: 42.6G → <strong style="color:var(--fg);">46.2G</strong></span>
            <div class="hstack" style="gap:8px;">
              <span class="m-btn sm">Copy Log</span>
              <span class="m-btn sm primary">Done</span>
            </div>
          </div>
        </div>
      </div>`
  }

  function editorOverlay() {
    return `
      <div class="sheet-overlay">
        <div class="sheet-modal" style="width:520px;">
          <div class="row-between">
            <div>
              <div style="font-size:14px;font-weight:600;">Edit Custom Playbook</div>
              <div class="muted" style="font-size:11px;">Writes directly to <span class="mono">recipes.toml</span></div>
            </div>
            ${pin(3, '可视化自定义剧本编辑弹层：支持名称、风险分级、执行命令与容量探测命令。', 'position:relative;top:0;left:0;', true)}
          </div>

          <div class="grid-2" style="gap:10px;">
            <div class="field-group">
              <span class="kicker">Playbook Name</span>
              <span class="input-pill wide">pnpm Store Prune</span>
            </div>
            <div class="field-group">
              <span class="kicker">Risk Level</span>
              <div class="seg" style="width:100%;justify-content:space-between;">
                <span class="seg-item active" style="flex:1;justify-content:center;height:21px;font-size:11px;">Safe</span>
                <span class="seg-item" style="flex:1;justify-content:center;height:21px;font-size:11px;">Moderate</span>
                <span class="seg-item" style="flex:1;justify-content:center;height:21px;font-size:11px;">High</span>
              </div>
            </div>
          </div>

          <div class="field-group">
            <span class="kicker">Description</span>
            <span class="input-pill wide" style="font-family:var(--sans);">清理未被引用的 pnpm 全局缓存包。</span>
          </div>

          <div class="field-group">
            <span class="kicker">Cleanup Command</span>
            <span class="input-pill wide code">pnpm store prune</span>
          </div>

          <div class="field-group">
            <span class="kicker">Estimate Probe (optional)</span>
            <span class="input-pill wide code">du -sh ~/Library/pnpm/store | awk '{print $1}'</span>
          </div>

          <div class="row-between" style="padding-top:2px;">
            <span class="m-btn sm" style="color:var(--crit);">${icon('trash', 'ico ico-sm')}Delete</span>
            <div class="hstack" style="gap:8px;">
              <span class="m-btn sm">Cancel</span>
              <span class="m-btn sm primary">${icon('check', 'ico ico-sm')}Save Playbook</span>
            </div>
          </div>
        </div>
      </div>`
  }

  window.SCREENS['cleanups-idle'] = () => windowShell('cleanups', idleContent()) +
    `<div class="note cell-note-list">紧凑双列 Grid 清理列表：内置与自定义剧本以 2 列紧凑卡片呈现，支持编辑、复制与一键运行。</div>`

  window.SCREENS['cleanups-confirm'] = () => windowShell('cleanups', idleContent() + confirmOverlay()) +
    `<div class="note cell-note-list">结果弹层：退出码、释放容量变化与可复制 stdout 日志。</div>`

  window.SCREENS['cleanups-editor'] = () => windowShell('cleanups', idleContent() + editorOverlay()) +
    `<div class="note cell-note-list">自定义剧本编辑弹层：新建或修改清理命令、风险等级与容量估算探测脚本。</div>`
})()
