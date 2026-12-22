SCREENS.tray = v => {
  const focus = v === 'focus'
  return `<div class="ui pop"><section>${line(mark+'　Diskhound','扫描　 •••')}
    <h2>82 GB <small>可用</small></h2>${line('过去 24 小时','−14 GB')}
    ${focus ? '<h3>DerivedData 增长最多</h3>已观察到增加 8 GB' : list}
    <footer>${button(focus?'查看空间变化':'检查 DerivedData')}</footer>
    <div class="anchor">${pin(focus?'只留一个调查入口':'选中目录，直接查看详情')}</div>
    ${line('设置　⌘,','退出　⌘Q')}</section></div>`
}
