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
function choice(label,k,items) {
  return pair(label,`<select aria-label="${label}" data-key="${k}">${items.map((v,i)=>
    `<option value="${i}" ${state[k]===i?'selected':''}>${v}</option>`).join('')}</select>`)
}
const forms = {
  general:()=>option('登录时启动','login')+option('菜单栏显示可用空间','metric')+
    option('程序坞显示图标','dock')+choice('容量单位','binary',['GB (1000)','GiB (1024)'])+
    choice('界面语言','english',['简体中文','English']),
  monitor:()=>amount('警告阈值','warn',[10,15,20],'GB')+amount('严重阈值','critical',[2,3,5],'GB')+
    amount('容量采样','sample',[30,60,120],'秒')+amount('目录扫描','interval',[5,10,30],'分钟')+
    amount('趋势保留','retention',[30,60,90],'天'),
  dirs:(blocked)=>state.dirs.map(({name,path})=>
    pair(`${name}<small class="dir-path">${path}</small>`,blocked && name==='桌面'
      ? `<span class="auth">未授权　${btn('grant','重新授权')}</span>`
      : btn('remove','移除','bare'))).join('')+
    pair(btn('add',icon('plus')+'添加目录','bare'),blocked?'3 个监控中':'4 个目录'),
  alerts:()=>option('低于阈值时通知我','notify')+pair('通知渠道','macOS 本地通知')+
    amount('通知冷却时间','cooldown',[15,30,60],'分钟'),
  config:()=>pair('监控配置','config.toml')+pair('自定义清理方案','recipes.toml')+
    pair('配置位置','<span class="code">~/.config/diskhound/</span>')
}
function settings(panel,blocked=false,overlay='') {
  return shell('settings',`<div class="settings"><aside>
    ${Object.entries(panels).map(([key,[label,ico]],i)=>
      (i===0?'<p>应用</p>':i===1?btn('shortcuts',icon('file')+'快捷键')+'<p>Diskhound</p>':'')+
      btn('panel:'+key,icon(ico)+label,key===panel?'current':'')).join('')}
    </aside><article><h2>${panels[panel][0]}${pin(1,'设置集中在小窗内，切换时尺寸不变')}</h2>
    <section>${forms[panel](blocked)}</section>
    <p>${{general:'快捷键仅在 Diskhound 位于前台时生效。',monitor:'容量和目录分别定时采样。',dirs:'主页和菜单栏显示过去 24 小时增长最多的三个目录。',
      alerts:'在监控页调整警告和严重阈值。',config:'自定义方案仍可在配置文件中维护。'}[panel]}</p>
    </article></div>${overlay}`)
}
for (const key of Object.keys(panels)) SCREENS[key]=()=>settings(key)

SCREENS.skipped = () => settings('dirs',true)

function shortcuts() {
  const group = (title,rows) => `<div class="key-group">
    <h3>${title}</h3>
    ${rows.map(([label,keys])=>pair(label,`<kbd>${keys}</kbd>`)).join('')}
  </div>`
  return `<div class="sheet"><div class="key-sheet" role="dialog" aria-label="快捷键">
    <div class="pair"><h2>快捷键</h2>${btn('close','完成')}</div>
    <p>Diskhound 位于前台时可用</p>
    <div class="key-columns">
      ${group('导航与窗口',[
        ['主页','⌘1'],['清理','⌘3'],['设置','⌘,'],['关闭窗口','⌘W']
      ])}
      ${group('常用操作',[
        ['立即扫描','⌘R'],['复制磁盘摘要','⇧⌘C'],['新建清理方案','⌘N'],['Diskhound 帮助','⇧⌘/']
      ])}
    </div>
  </div></div>`
}
SCREENS.shortcuts = () => settings('general',false,shortcuts())
