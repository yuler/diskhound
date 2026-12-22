if (!demo) {
  document.body.innerHTML = '<h1 class="board-title">Diskhound · 黑色小窗　<a href="?demo">试用小窗 ↗</a></h1>'
  const states = entries => entries.map(([id,label])=>({id,label}))
  window.ROWS = [
    {id:'tray',no:'01',title:'菜单栏',notes:['300 px 宽。直接查看余量、固定阈值和最近增长。']},
    {id:'home',no:'02',title:'主页',notes:['左侧容量环，右侧只读趋势和三个目录。']},
    {no:'03',title:'单项清理',notes:['操作和反馈都留在原行。'],
      states:states([['cleanups','待清理'],['completed','完成反馈']])},
    {no:'04',title:'设置',notes:['保留 01 的分组侧栏，所有设置共用一个小窗。'],
      states:states(Object.entries(panels).map(([key,[name]])=>[key,name]))}
  ]
  window.VARIANTS = [{
    name:'Diskhound · 黑色小窗',meta:'macOS',
    concept:'菜单栏看余量，需要更多信息时才打开小窗。',
    traits:['660 × 420 主窗','主页、清理、设置','固定黑色外观'],
    screens:SCREENS
  }]
}
