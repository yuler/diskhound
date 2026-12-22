SCREENS.review = v => {
  const focus = v==='focus'
  return frame(`<section><h3>${focus?'确认清理编译缓存？':'按顺序执行 3 条命令'}</h3>
    ${commands.slice(0,focus?1:3).map(([n,c],i)=>`<h4>${i+1}　${n}</h4><div class="code">${c}</div>`).join('')}
    ${focus?'<h3>下次构建会变慢</h3>目标占用 18 GB，实际变化将在执行后测量。':''}
    <div class="anchor">高风险和自定义命令需逐项确认${pin('命令改变后必须重新检查')}</div>
    <footer>取消　　 ${button('确认执行')}</footer></section>`,'dialog','检查清理方案')
}
