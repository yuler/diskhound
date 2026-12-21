// Prototype only. System actions display a preview and never change the Mac.
const shortcuts=[
  ['首页','⌘1'],['监控目录','⌘2'],['清理方案','⌘3'],['活动','⌘4'],
  ['查看活动','⇧⌘L'],['查找目录','⌘F'],['立即扫描','⌘R'],['复制磁盘状态摘要','⇧⌘C'],
  ['新建清理方案','⌘N'],['设置','⌘,'],['Diskhound 帮助','⇧⌘/'],
  ['前往目录','⇧⌘G'],['返回上一级','⌘↑'],['打开所选目录','⌘↓'],
  ['在 Finder 中显示','⇧⌘F'],['显示或隐藏检查器','⌘I'],['查看所选目录详情','空格']
]
function settings(){
  const toggle=(key,title)=>`<label><input type="checkbox" ${prefs[key]?'checked':''} onchange="prefs['${key}']=this.checked">${title}</label>`
  const number=(key,title)=>`<label class="between">${title}<input type="number" min="1" value="${prefs[key]}" onchange="this.value=prefs['${key}']=Math.max(1,+this.value);render()"></label>`
  const field=(key,title)=>`<label class="between">${title}<input type="text" value="${esc(prefs[key]||'')}" onchange="prefs['${key}']=this.value"></label>`
  const select=(key,title,items)=>`<label class="between">${title}<select onchange="prefs['${key}']=this.value">${items.map(i=>`<option ${prefs[key]===i?'selected':''}>${i}</option>`).join('')}</select></label>`
  const group=(title,body)=>`<details name="prefs"><summary>${title}</summary>${body}</details>`
  show('设置',`<p>原型预览 · 设置仅在本次预览中保留</p>
    <div class="event">Diskhound <button onclick="checkUpdate(this)">检查更新…</button></div>
    ${group('快捷键',shortcuts.map(([action,key])=>`<div class="event between">${action}<kbd>${key}</kbd></div>`).join('')+'<p>原生应用快捷键。浏览器可能优先处理部分组合键。</p>')}
    ${group('通用',select('theme','外观',['跟随系统','浅色','深色'])+select('language','语言',['简体中文','English'])+select('unit','容量单位',['GB','GiB'])+toggle('launch','登录时启动')+toggle('menubar','菜单栏显示剩余空间')+toggle('dock','在程序坞显示'))}
    ${group('监控',number('warn','警告阈值 (GB)')+number('critical','紧急阈值 (GB)')+number('interval','采样间隔 (分钟)')+number('scan','目录扫描间隔 (分钟)')+number('cooldown','告警冷却 (分钟)')+number('history','历史保留 (天)'))}
    ${group('监控目录',dirs.map(d=>'<div class="event">'+esc(d[0])+'<small>'+esc(d[3])+'</small></div>').join('')+`<form class="flex" onsubmit="addFolder(event)"><input name="path" placeholder="~/Downloads" required><button>添加</button><button type="button" onclick="this.form.path.value='~/.Trash';this.form.requestSubmit()">监控废纸篓</button></form>`)}
    ${group('告警',toggle('notify','macOS 本地通知')+field('hook','命令钩子')+field('webhook','Webhook')+'<button onclick="this.textContent=\'已模拟发送测试告警\'">测试告警</button>')}
    ${group('更新',toggle('auto','自动检查更新')+toggle('download','在后台下载更新')+'<div class="event"><a href="https://github.com/yuler/diskhound/releases" target="_blank" rel="noopener">更新日志 ↗</a><button onclick="checkUpdate(this)">检查更新…</button></div>')}
    ${group('高级',fileActions())}
    ${group('关于 Diskhound','<p>Diskhound · macOS</p><div class="event"><a href="https://github.com/yuler/diskhound#readme" target="_blank" rel="noopener">帮助 ↗</a><button onclick="this.textContent=\'已模拟安装到 ~/.local/bin\'">安装命令行工具</button></div>')}
    <button class="primary" onclick="modal.close()">完成</button>`)
}
function fileActions(){
  return ['打开 config.toml','打开 recipes.toml','打开配置目录','从磁盘重新加载'].map(s=>`<button onclick="this.textContent='已模拟${s}'">${s}</button>`).join('')
}
function addFolder(e){
  e.preventDefault()
  const path=e.target.elements.path.value.trim()
  if(!path||dirs.some(d=>d[3]===path))return
  dirs.push([path.split('/').filter(Boolean).at(-1)||path,0,0,path])
  render()
  settings()
  modal.querySelectorAll('details')[3].open=true
}
function checkUpdate(button){
  button.disabled=true
  button.textContent='正在检查…'
  setTimeout(()=>{button.textContent='已是最新版本（模拟）';button.disabled=false},900)
}
function activity(){
  const filter=(name,options)=>`<select aria-label="${name}" onchange="filterEvents()">${options.map(o=>'<option>'+o+'</option>').join('')}</select>`
  show('最近活动',`<input type="search" placeholder="搜索活动" oninput="filterEvents()">
    <div class="flex" style="flex-wrap:wrap;margin-bottom:14px">
    ${filter('时间',['90 天','24 小时','7 天','30 天'])}
    ${filter('类型',['全部','清理','骤降','告警'])}
    ${filter('结果',['所有结果','成功','失败或停止'])}</div><div id="events"></div>`)
  filterEvents()
}
function filterEvents(){
  const [period,type,outcome]=modal.querySelectorAll('select')
  const search=modal.querySelector('input').value.toLowerCase()
  document.querySelector('#events').innerHTML=events.filter(([msg,time])=>
    msg.toLowerCase().includes(search)&&!(period.selectedIndex===1&&time.includes('昨天'))&&
    (!type.selectedIndex||msg.includes(type.value))&&
    (!outcome.selectedIndex||outcome.selectedIndex===(/失败|停止/.test(msg)?2:1))
  ).map(([msg,time])=>`<div class="event">${esc(msg)}<small>${time}</small></div>`).join('')||'<p>暂无匹配活动</p>'
}
function home(){modal.close();findDir(false);order=0;rows()}
addEventListener('keydown',e=>{
  if(e.key==='Escape'&&!modal.open&&searching){findDir(false);return}
  if(e.target.closest('input,textarea,select,[contenteditable]'))return
  if(modal.open&&modal.querySelector('#running'))return
  const key=e.key.toLowerCase()
  const actions={
    '1':home,'2':()=>findDir(),'3':cleanup,'4':activity,',':settings,
    f:()=>findDir(),r:()=>{modal.close();document.querySelector('#scan').click()},
    n:()=>editRecipe(),i:()=>expandRow(selectedDir),arrowup:home,
    arrowdown:()=>{expanded=selectedDir;rows()}
  }
  const shift={l:activity,c:copySummary,g:()=>findDir(),f:finder,'?':()=>window.open('https://github.com/yuler/diskhound#readme','_blank','noopener')}
  const action=(e.metaKey||e.ctrlKey)?(e.shiftKey?shift:actions)[key]:
    key===' '&&!modal.open&&!e.target.closest('button')?actions.i:null
  if(action){e.preventDefault();action()}
})
