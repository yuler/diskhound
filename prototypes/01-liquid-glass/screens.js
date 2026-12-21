/* Manifest for Diskhound macOS — single-column board with live 6-preset theme switcher. */
(function () {
  window.ROWS = [
    {
      id: 'tray',
      no: '01',
      title: 'Menu Bar Tray',
      group: 'Menu Bar',
      notes: [
        '常驻菜单栏图标 + 等宽剩余空间数字。',
        '按钮为扁平实体/描边样式，不使用液态玻璃效果。',
      ],
    },
    {
      id: 'home',
      no: '02',
      title: 'Home Dashboard',
      group: 'Main Window',
      notes: [
        '左窄右宽两栏 Bento：左栏摘要环与指标，右栏趋势图 + Top 3 目录。',
      ],
    },
    {
      id: 'cleanups',
      no: '03',
      title: 'Cleanup Playbooks',
      group: 'Main Window',
      notes: [
        '03a 紧凑列表、03b 执行结果弹层、03c 自定义剧本编辑弹层并排展示。',
      ],
      states: [
        { id: 'cleanups-idle', label: 'Compact Grid' },
        { id: 'cleanups-confirm', label: 'Result Sheet' },
        { id: 'cleanups-editor', label: 'Custom Editor' },
      ],
    },
    {
      id: 'settings',
      no: '04',
      title: 'Settings',
      group: 'Main Window',
      notes: [
        '常规左右布局：左侧分组 Side Menu（App / Diskhound），右侧对应设置表单。',
      ],
      states: [
        { id: 'settings-general', label: 'General' },
        { id: 'settings-monitoring', label: 'Monitoring' },
      ],
    },
  ]

  const map = {}
  for (const row of window.ROWS) {
    if (row.states && row.states.length) {
      for (const st of row.states) {
        map[st.id] = () => window.SCREENS[st.id]()
      }
    } else {
      map[row.id] = () => window.SCREENS[row.id]()
    }
  }

  window.VARIANTS = [
    {
      name: 'Diskhound · Minimal',
      concept: '仅保留一套精简设计稿；使用顶部主题切换条实时预览 Vercel / Linear / Apple / Notion / Cursor / Grok 六套配色标准（底部可继续切换 Light / Dark）。',
      traits: [
        '按钮全面去除液态玻璃/模糊高光，回归扁平克制',
        '颜色 Token 全部抽离至 [data-theme="*"]，可直接映射 SwiftUI Color',
        '保留 Light / Dark 双模式，共 6 × 2 = 12 种配色组合',
        '圆角与描边对比度也会随所选设计系统微调',
      ],
      meta: 'Switch theme above',
      screens: map,
    },
  ]
})()
