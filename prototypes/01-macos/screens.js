const states = entries => entries.map(([id,label])=>({id,label}))
window.ROWS = [
  {id:'tray',no:'01',title:'菜单栏',notes:['300 px 宽。直接查看余量、固定阈值和最近增长。']},
  {states:states([['home','概览'],['scanning','扫描中']]),no:'02',title:'主页',notes:['左侧容量环，右侧只读趋势和三个目录。']},
  {no:'03',title:'单项清理',notes:['每个方案独立清理，完成后在卡片内反馈。'],
    states:states([['cleanups','待清理'],['completed','完成反馈'],['editor','新建方案弹窗']])},
  {no:'04',title:'设置',notes:['「通用」后附快捷键弹窗，查看两列快捷键。'],
    states:states([['general','通用'],['shortcuts','快捷键弹窗'],['monitor','监控'],['dirs','目录'],['alerts','告警'],['config','配置']])},
  {no:'05',title:'目录访问',notes:['首次访问时说明用途，拒绝后可按目录恢复。','跳过的目录不参与增长排名，其他目录照常监控。'],
    states:states([['request','首次访问'],['denied','已拒绝'],['trash','废纸篓受限'],['skipped','跳过后重新授权']])}
]
window.VARIANTS = [{
  name:'Diskhound · 小窗',meta:'macOS',
  concept:'菜单栏看余量，需要更多信息时才打开小窗。',
  traits:['660 × 420 主窗','主页、清理、设置','浅色与深色同步切换'],
  screens:SCREENS
}]
