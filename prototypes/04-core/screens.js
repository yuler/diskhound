const pages = [
  ['tray','菜单栏','先判断可用空间，再决定是否打开窗口。'],
  ['mainHome','概览','A 为尚无趋势采样的状态。B、C 展示采样后如何追查变化。'],
  ['mainExplorer','目录','定位增长来源，保留搜索、筛选、排序、下钻和检查器。'],
  ['mainCleanups','清理','目录大小与预计释放量分开。运行时可停止队列。'],
  ['review','执行确认','检查命令、影响和顺序。执行后显示实测变化及退出状态。'],
  ['editor','方案编辑','名称、说明、命令、路径与风险分开填写。已有方案可删除。'],
  ['mainActivity','活动','按天回看骤降、告警与清理结果。'],
  ['General','通用','外观、语言、单位和系统行为。'],
  ['Monitoring','监控','阈值、采样间隔、冷却和历史保留。'],
  ['Directories','监控目录','添加、移除路径或监控废纸篓。'],
  ['Alerts','告警','通知、命令钩子、Webhook 和渠道测试。'],
  ['shortcuts','快捷键','前台快捷键按操作范围分组。'],
  ['updates','更新','区分正式发行版与本地构建。'],
  ['about','关于','提供版本信息与官网入口。'],
  ['Config','高级','保留配置文件、重新加载和 CLI 安装入口。']
]
window.ROWS = pages.map(([id,title,note],i)=>({
  id,title,no:String(i+1).padStart(2,'0'),notes:[note],
  group:i<3?'01　发现变化':i<7?'02　处理与回看':'03　设置'
}))
ROWS[2].states = [
  {id:'mainExplorer', label:'目录列表'},
  {id:'inspect', label:'目录检查器'}
]
function native(id) {
  return `<div class="native ${id}"><img class="day" src="shots/light-${id}.png" alt="${id} 浅色">
    <img class="night" src="shots/dark-${id}.png" alt="${id} 深色"></div>`
}
function column(id,name,concept,traits) {
  return {name,concept,traits,meta:name, screens:Object.fromEntries(ROWS.flatMap(r=>r.states || [r]).map(r=>[
    r.id,()=>id==='current'?native(r.id):SCREENS[r.id](id)
  ]))}
}
window.VARIANTS = [
  column('current','现版 · SwiftUI','macOS 原生视图截图，使用演示数据。',['ff90abd','四个主窗口入口','八个设置页']),
  column('focus','逐步处理','从一次空间骤降出发，每步突出一个动作。',['菜单栏给出主要变化','默认聚焦一个目录','设置按任务分组']),
  column('browse','目录工作台','固定目录列表，在同一窗口切换检查与处理。',['常驻监控目录','并排检查详情','批量检查命令'])
]

// The board's 10% minimum cuts off the first rows on most laptops.
// Start at the top with all three columns visible, then respect saved navigation.
try {
  const key = 'layout-board-view:' + location.pathname
  if (!localStorage.getItem(key)) {
    const z = Math.min(1, Math.max(0.1, innerWidth / 3952))
    localStorage.setItem(key, JSON.stringify({ x: (innerWidth - 3952 * z) / 2, y: 48, z }))
  }
} catch { /* The board can still open without saved navigation. */ }
