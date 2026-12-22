SCREENS.mainCleanups = v => page(v,2,v==='focus'
  ? `<h4>所选目录 / DerivedData</h4><h2>清理编译缓存</h2>
     下次构建时 Xcode 会重新生成这些文件。<h3 class="code">${path}</h3>
     ${item('目标大小','18 GB')}${item('预计释放','尚未测量')}
     <footer>${line('其他方案　⌄　　 新建 ⌘N　　•••',button('检查命令…'))}</footer>`
  : `${line('⌕　搜索方案','全部 ⌄　　新建 ⌘N　　•••')}<h3>可重建的缓存</h3>
     ${commands.map(([n])=>item('☑　'+n,'查看命令 ›')).join('')}
     <h3>需谨慎</h3>${item('□　Docker','查看影响 ›')}
     <footer>${line('已选 3 项　·　预计释放未知',button('检查 3 条命令…'))}</footer>`,
  v==='focus'?'保留目录上下文，更多菜单收纳 TOML':'选择后再显示批量操作和估算', 'footer')
