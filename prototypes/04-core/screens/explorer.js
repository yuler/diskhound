SCREENS.mainExplorer = v => {
  return page(v,1,line('⌕　搜索名称或路径　⌘F','24 小时 ⌄　 增长排序 ⌄　 筛选 ⌄')+
    (v==='focus' ? `<h3>目录变化</h3>${list}${line('所选目录　·　可重新构建',button('查看详情　空格键'))}`
    : `<h3>按增长排序</h3>${list}<footer>在 Finder 中显示　　 ${button('打开检查器　⌘I')}</footer>`),
    v==='focus'?'空格键展开路径、子目录和 Finder 入口':'检查器跟随选择，⌘I 收起', 'article > :last-child')
}

SCREENS.inspect = v => {
  const focus = v==='focus'
  const details = `<h3>DerivedData</h3><div class="code">${path}</div>
    ${item('读取状态','可用')}${item('当前大小','18 GB')}${item('过去 24 小时','+8 GB　 +80%')}
    ${item('子目录','按需读取 ›')}<footer>在 Finder 中显示　　 ${button('查看清理方案')}</footer>`
  if (focus) return annotated(frame(`<section>${details}</section>`,'dialog','目录详情'),
    '关闭详情后回到原来的选择','footer')
  return page(v,1,`<div class="spread">监控目录　 /　 DerivedData<span>收起检查器　⌘I</span></div>
    <div class="split"><div><h3>可用空间 · 24 小时</h3>${chart}</div><div>${details}</div></div>`,
    '切换目录时保留检查器')
}
