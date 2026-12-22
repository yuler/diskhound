const recipes = [
  ['Homebrew 缓存','移除旧版本的下载文件。'],
  ['Xcode 编译缓存','下次构建时会重新生成索引。'],
  ['pnpm 存储','移除项目不再引用的软件包。'],
  ['模拟器缓存','清理已失效的模拟器数据。']
]
SCREENS.cleanups = (finished=false) => shell('cleanups',`
  <div class="clean">
    <div class="pair"><h2>清理缓存</h2><span>一次清理一项</span></div>
    ${recipes.map(([name,desc],i)=>{
      const done=state.done.has(i) || (finished && i===0)
      const running=state.busy===i
      return `<section class="recipe"><div><h3>${name}</h3><p>${desc}</p></div>
        ${!i?pin(1,done?'完成后在原位反馈':'每项独立操作'):''}
        ${done?'<strong class="success">'+icon('check')+'已完成</strong>':
          btn('clean:'+i,running?'清理中…':'清理',running?'working':'primary')}
      </section>`
    }).join('')}
  </div>`)
SCREENS.completed = () => SCREENS.cleanups(true)
