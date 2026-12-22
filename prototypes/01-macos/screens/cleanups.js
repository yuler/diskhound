const recipes = [
  {name:'Homebrew 缓存',desc:'移除旧版本的下载文件。'},
  {name:'Xcode 编译缓存',desc:'下次构建时会重新生成索引。'},
  {name:'pnpm 存储',desc:'移除项目不再引用的软件包。'},
  {name:'模拟器缓存',desc:'清理已失效的模拟器数据。'}
]
function recipeCard(recipe,i,finished,overlay) {
  const done=finished && i===0
  return `<section class="recipe">
    <h3>${icon(['folder','sliders','file','sparkle'][i])}${recipe.name}</h3>
    <p>${recipe.desc}</p>
    <footer>
      ${!overlay && !i?pin(1,done?'只在当前卡片反馈结果':'一次只清理这一项'):''}
      ${done?'<strong class="success">'+icon('check')+'已完成</strong>':
        btn('clean:'+i,'清理','primary')}
    </footer>
  </section>`
}

function editor() {
  return `<div class="sheet"><div class="editor" role="dialog" aria-label="新建方案">
    <h2>新建方案${pin(1,'保存方案不会执行命令')}</h2>
    <label>名称<input placeholder="方案名称" readonly></label>
    <label>说明<input placeholder="描述清理内容" readonly></label>
    <label>自定义命令<input class="code" placeholder="输入清理命令" readonly></label>
    <label>目标路径<input class="code" placeholder="可选" readonly></label>
    <footer>${btn('cancel','取消')}${btn('save','保存','primary')}</footer>
  </div></div>`
}

function cleanupList({finished=false,overlay=false}={}) {
  return shell('cleanups',`<div class="clean">
    <div class="pair"><h2>清理缓存</h2>${btn('new',icon('plus')+'新建方案')}</div>
    <div class="recipes">${recipes.map((r,i)=>recipeCard(r,i,finished,overlay)).join('')}</div>
  </div>${overlay?editor():''}`)
}
SCREENS.cleanups = () => cleanupList()
SCREENS.completed = () => cleanupList({finished:true})
SCREENS.editor = () => cleanupList({overlay:true})
