if (demo) {
  document.body.className='demo'
  document.body.innerHTML='<div class="menubar dh"></div><main></main><div class="hint">演示数据 · 不会修改磁盘　 <a href="?mode=dark">查看画板 ↗</a></div>'
  const main=document.querySelector('main')
  const bar=document.querySelector('.menubar')
  let previousTab
  const render=()=>{
    main.classList.toggle('switching',previousTab!==state.tab)
    previousTab=state.tab
    bar.innerHTML=menu()
    main.innerHTML=state.tab==='closed'?'':state.tab==='settings'?settings(state.panel):SCREENS[state.tab]()
    document.body.classList.toggle('scanning',state.scanning)
    main.querySelectorAll('.recipe button').forEach(el=>el.disabled=state.busy!==null)
    fit()
  }
  function fit() {
    const el=main.firstElementChild
    if (!el) return
    const k=Math.min(1,(innerWidth-20)/el.offsetWidth,(innerHeight-100)/el.offsetHeight)
    el.style.transform='scale('+Math.max(.25,k)+')'
  }
  function scanNow() {
    if (state.scanning) return
    state.scanning=true
    render()
    setTimeout(()=>{
      state.scanning=false
      state.time=new Date().toTimeString().slice(0,8)
      render()
    },950)
  }
  function clean(i) {
    if (state.busy!==null) return
    state.busy=i
    render()
    setTimeout(()=>{
      state.done.add(i)
      state.busy=null
      render()
      setTimeout(()=>{
        state.done.delete(i)
        if(state.tab==='cleanups') render()
      },2400)
    },1000)
  }
  document.addEventListener('click',e=>{
    const el=e.target.closest('[data-act-dh]')
    if (!el) return
    const [act,v]=el.dataset.actDh.split(':')
    if (act==='scan') return scanNow()
    if (act==='clean') return clean(Number(v))
    if (act==='toggle') {
      state[v]=!state[v]
      el.setAttribute('aria-checked',state[v])
      bar.innerHTML=menu()
      return
    }
    if (act==='tray') state.tab=state.tab==='tray'?'home':'tray'
    if (act==='close') state.tab='closed'
    if (act==='remove') state.dirs.splice(Number(v),1)
    if (['tab','panel','period'].includes(act)) state[act]=v
    render()
  })
  main.addEventListener('change',e=>{
    if(e.target.dataset.key) state[e.target.dataset.key]=Number(e.target.value)
  })
  main.addEventListener('submit',e=>{
    e.preventDefault()
    const input=e.target.querySelector('input')
    const path=input.value.trim().replace(/\/+$/, '')
    const name=path.split('/').pop()
    if (!name || state.dirs.some(d=>(d[3] || d[0])===path)) {
      input.setCustomValidity(name?'该路径已添加':'请输入目录路径')
      input.reportValidity()
      input.oninput=()=>input.setCustomValidity('')
      return
    }
    state.dirs.push([name,0,0,path])
    render()
  })
  addEventListener('keydown',e=>{
    if(e.key==='Escape') {state.tab='home';render()}
    if((e.metaKey||e.ctrlKey)&&e.key==='r') {e.preventDefault();scanNow()}
  })
  addEventListener('resize',fit)
  render()
}
