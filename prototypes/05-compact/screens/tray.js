function menu() {
  return btn('tray',brand+(state.metric?state.free.toFixed(1)+'G':''),'status','Diskhound 菜单栏')
}
SCREENS.tray = () => `<div class="dh tray">
  <div class="pair"><h2>${brand} Diskhound <i class="pulse"></i></h2>
    ${pin(1,'菜单栏只显示图标和可用空间')}${btn('tab:settings',icon('sliders'),'bare','设置')}</div>
  <section>${ring()}${capacity()}</section>
  ${pair('24 小时增长',state.time)}${directories()}
  <footer>${scan()}${btn('tab:home',icon('arrowUpRight')+'主页','primary')}${btn('close',icon('power'),'','关闭演示窗口')}</footer>
</div>`
