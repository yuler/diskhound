const panels = {
  general:['通用','sparkle'],monitor:['监控','sliders'],dirs:['目录','folder'],
  alerts:['告警','bell'],config:['配置','file']
}
function option(label,k) {
  return pair(label,`<button class="toggle" role="switch" aria-label="${label}" aria-checked="${state[k]}" data-act-dh="toggle:${k}"></button>`)
}
function amount(label,k,values,unit) {
  return pair(label,`<select aria-label="${label}" data-key="${k}">${values.map(v=>
    `<option value="${v}" ${state[k]===v?'selected':''}>${v} ${unit}</option>`).join('')}</select>`)
}
const forms = {
  general:()=>option('登录时启动','login')+option('菜单栏显示可用空间','metric')+pair('容量单位','GB'),
  monitor:()=>amount('警告阈值','warn',[10,15,20],'GB')+amount('严重阈值','critical',[2,3,5],'GB')+
    amount('容量采样','sample',[30,60,120],'秒')+amount('目录扫描','interval',[5,10,30],'分钟'),
  dirs:()=>state.dirs.map((dir,i)=>pair(esc(dir[3] || dir[0]),btn('remove:'+i,'移除','bare'))).join('')+
    `<form><input class="code" aria-label="监控路径" placeholder="~/Library/Caches" maxlength="52" required>
      <button>${icon('plus')}添加</button></form>`,
  alerts:()=>option('低于阈值时通知我','notify')+pair('通知渠道','macOS 本地通知')+
    pair('通知冷却时间','30 分钟'),
  config:()=>pair('监控配置','config.toml')+pair('自定义清理方案','recipes.toml')+
    pair('配置位置','<span class="code">~/.config/diskhound/</span>')
}
function settings(panel) {
  return shell('settings',`<div class="settings"><aside>
    ${Object.entries(panels).map(([key,[label,ico]],i)=>
      (i===0?'<p>应用</p>':i===1?'<p>Diskhound</p>':'')+
      btn('panel:'+key,icon(ico)+label,key===panel?'current':'')).join('')}
    </aside><article><h2>${panels[panel][0]}${pin(1,'设置集中在小窗内，切换时尺寸不变')}</h2>
    <section>${forms[panel]()}</section>
    <p>${{general:'使用固定的黑色外观。',monitor:'容量和目录分别定时采样。',dirs:'手动添加监控路径，主页只显示增长前三项。',
      alerts:'在监控页调整警告和严重阈值。',config:'自定义方案仍可在配置文件中维护。'}[panel]}</p>
    </article></div>`)
}
for (const key of Object.keys(panels)) SCREENS[key]=()=>settings(key)
