window.SCREENS = {}
const mark = '<img class="hound" src="../../website/public/favicon-32x32.png" alt="">'
const button = text => `<b class="action">${text}</b>`
const pin = text => `<span class="pin pin-r" data-note="${text}">1</span>`
const item = (name, value, selected = false) =>
  `<div class="entry ${selected ? 'chosen' : ''}"><span>${name}</span><strong>${value}</strong></div>`
const line = (a,b) => `<div class="spread"><span>${a}</span><span>${b}</span></div>`
const chart = `<svg class="trend" viewBox="0 0 600 116" preserveAspectRatio="none">
  <path d="M0 16H600M0 57H600M0 98H600" stroke="var(--line)" />
  <path d="M0 16H86V21H172V27H270V32H355V38H439V91H525V98H600V116H0Z" fill="var(--acc)"/>
  <path d="M0 16H86V21H172V27H270V32H355V38H439V91H525V98H600" fill="none" stroke="var(--pri)" stroke-width="2.5"/>
  <circle cx="439" cy="91" r="5" fill="var(--pri)"/></svg>
  ${line('昨天 · 96 GB','6 小时前骤降 8 GB　　现在 · 82 GB')}`
const folders = [['DerivedData',18,'+8'],['Docker',32,'+3'],['Caches',9,'+1'],['Downloads',6,'−1']]
const list = folders.map(([name,size,change],i) =>
  item(`<i class="folder"></i>${name}`,`<small>${size} GB</small>　${change} GB`,!i)).join('')
const path = '~/Library/Developer/Xcode/DerivedData'
const commands = [
  ['Xcode 编译缓存', 'rm -rf '+path+'/*'],
  ['Homebrew 旧下载','brew cleanup --prune=all -s'],
  ['pnpm 未引用包','pnpm store prune']
]
function frame(content, cls='', title='Diskhound') {
  return BOARD.frame('desktop', `<div class="ui">${content}</div>`, {cls,title})
}
function annotated(content,note,target) {
  const root = document.createElement('template')
  root.innerHTML = content
  const el = root.content.querySelector(target)
  el.classList.add('target')
  el.insertAdjacentHTML('beforeend',pin(note))
  return root.innerHTML + '<div class="note caption">1　'+note+'</div>'
}
function page(v, index, content, note, target) {
  const focus = v === 'focus'
  const tabs = ['概览','目录','清理','活动']
  const top = focus
    ? line(`${mark}　${tabs.map((t,i)=>i===index ? '<b>'+t+'</b>' : t).join('　　 ')}`, '扫描 ⌘R　　 设置 ⌘,')
    : line('Macintosh HD　/　'+tabs[index], '刷新 ⌘R　　•••')
  const rail = focus ? '' : `<aside>${mark}<h3>82 GB 可用</h3>
    ${tabs.map((t,i)=>item(t,'⌘'+(i+1),index===i)).join('')}
    <h4>监控目录</h4>${folders.map(([t,,d])=>item(t,d)).join('')}
    <h4>设置　⌘,</h4></aside>`
  return annotated(frame(`${rail}<section class="${focus?'focus':''}"><header>${top}</header>
    <article>${content}</article></section>`), note,
    target || 'article > .spread')
}
const preferences = ['通用','监控','目录','告警','快捷键','更新','关于','高级']
function setting(v,index,rows,note) {
  const focus = v==='focus'
  const groups = ['应用','监控','监控','监控','应用','应用','应用','高级']
  const rail = focus ? '' : `<aside><h3>设置</h3>
    ${preferences.map((t,i)=>item(t,'',index===i)).join('')}</aside>`
  const top = focus ? line('‹　所有设置　 /　'+groups[index], '⌕　查找设置') : line('⌕　查找设置','config.toml　 已同步')
  const body = rows.map(([k,val])=>item(k,val)).join('')
  return annotated(frame(`${rail}<section><header>${top}</header><article>
    <h3>${index===6 ? mark+'　Diskhound' : preferences[index]}</h3>
    ${body}
    ${[1,2,3].includes(index)?'<footer>还原　　 '+button('保存')+'</footer>':''}
    </article></section>`, 'prefs','Diskhound 设置'),note,'article .entry:nth-of-type('+[1,2,5,2,1,3,2,4][index]+')')
}
