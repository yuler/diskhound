const commands=['brew cleanup --prune=all -s','清理 ~/Library/Developer/Xcode/DerivedData','清理 Runner 中超过 7 天的临时构建目录']
const results=[]
function cleanup(){
  show('清理方案',`<div class="flex"><input type="search" placeholder="搜索清理方案" oninput="searchRecipes(this.value)"><button style="flex-shrink:0" onclick="editRecipe()">＋ 新建方案</button></div>
    <p>仅模拟清理，不执行命令或删除文件。</p>
    ${recipes.map(([name,gb],i)=>`<div class="recipe">
      <label><input type="checkbox" value="${i}" onchange="estimate()" ${cleaned.has(i)?'disabled':''}>${esc(name)}<small>${cleaned.has(i)?'已清理':gb?gb+' GB':'自定义'}</small></label>
      <details><summary>命令和输出</summary>
      <p>${esc(commands[i])}</p><p>${results[i]||'尚未运行'}</p>
      <div class="flex"><button onclick="copyRecipe(${i},this)">复制命令</button>${i>2?`<button onclick="editRecipe(${i})">编辑方案</button>`:''}</div></details>
    </div>`).join('')}
    <div class="between"><button onclick="this.textContent='已刷新'">刷新</button><button onclick="this.textContent='模拟打开 recipes.toml'">打开 TOML</button></div>
    <button id="run" class="primary" onclick="review()" disabled>检查并运行</button>`)
}
function searchRecipes(value){
  modal.querySelectorAll('.recipe').forEach((el,i)=>{
    el.hidden=!recipes[i][0].toLowerCase().includes(value.toLowerCase())
  })
}
async function copyRecipe(i,btn){
  try{await navigator.clipboard.writeText(commands[i]);btn.textContent='已复制'}
  catch{btn.textContent='请选中文本复制'}
}
function editRecipe(i=recipes.length){
  show('清理方案',`<form onsubmit="saveRecipe(event,${i})">
    <label>名称<input required name="title" value="${esc(recipes[i]?.[0]||'')}"></label>
    <textarea placeholder="清理命令（原型不会执行）" name="command" required>${esc(commands[i]||'')}</textarea>
    <button class="primary">保存</button></form>`)
}
function saveRecipe(e,i){
  e.preventDefault()
  const fields=e.target.elements
  recipes[i]=[fields.title.value,0,null]
  commands[i]=fields.command.value
  cleaned.delete(i)
  cleanup()
}
function selected(){return [...modal.querySelectorAll('input:checked')].map(el=>Number(el.value))}
function estimate(){
  const btn=document.querySelector('#run')
  const ids=selected()
  const amount=ids.reduce((sum,i)=>sum+recipes[i][1],0)
  btn.disabled=!ids.length
  btn.textContent='检查并运行'+(ids.length?'　·　'+ids.length+' 项':'')+(amount?'　·　约 '+amount.toFixed(1)+' GB':'')
}
function review(){
  const ids=selected()
  show('确认清理',ids.map(i=>`<div class="event">${esc(recipes[i][0])}<small>${recipes[i][1]||'—'} GB</small></div><p>${esc(commands[i])}</p>`).join('')+
    '<p>模拟运行，不会改动磁盘。</p><button class="primary" id="confirm">确认清理</button><button onclick="cleanup()">返回</button>')
  document.querySelector('#confirm').onclick=()=>runQueue(ids)
}
function runQueue(ids){
  const before=free
  let timer
  function next(){
    const i=ids.shift()
    if(i===undefined){finish(before);return}
    const [name,gb,dir]=recipes[i]
    show('正在清理',`<p id="running">${esc(name)}　·　剩余 ${ids.length} 项</p><button class="primary" id="stop">停止队列</button>`)
    function stop(){
      clearTimeout(timer)
      modal.oncancel=null
      results[i]='已停止'
      events.unshift(['已停止清理 '+name,'刚刚'])
      render()
      statusText('清理已停止，已释放 '+(free-before).toFixed(1)+' GB')
    }
    modal.oncancel=stop
    modal.querySelectorAll('button').forEach(button=>button.onclick=()=>{stop();modal.close()})
    timer=setTimeout(()=>{
      modal.oncancel=null
      if(gb){
        cleaned.add(i)
        free+=gb
        dirs[dir][1]-=gb
        dirs[dir][2]-=gb
      }
      results[i]='模拟完成，释放 '+gb+' GB'
      events.unshift(['清理 '+name+'，释放 '+gb+' GB','刚刚'])
      next()
    },1200)
  }
  next()
}
function finish(before){
  modal.close()
  render()
  const counter=document.querySelector('.num b')
  const start=performance.now()
  function tick(now){
    const t=Math.min(1,(now-start)/650)
    counter.textContent=(before+(free-before)*(1-(1-t)**3)).toFixed(1)
    if(t<1)requestAnimationFrame(tick)
  }
  if(!matchMedia('(prefers-reduced-motion:reduce)').matches)requestAnimationFrame(tick)
  document.querySelector('#status').textContent='已释放 '+(free-before).toFixed(1)+' GB　·　清理完成'
}


