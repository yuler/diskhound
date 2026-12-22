SCREENS.mainHome = v => page(v,0,v==='focus'
  ? `<h2>82 GB <small>可用 / 512 GB</small></h2>${line('24 小时减少 14 GB　·　警告 10 GB　严重 5 GB','1 小时　 <b>24 小时</b>　 7 天　 30 天')}
     ${chart}<h3>增长最多的是 DerivedData</h3>
     ${line('监控目录净增 11 GB，另有 3 GB 未解释。',button('检查增长的目录'))}`
  : `<h3>可用空间　82 GB</h3>${line('过去 24 小时　−14 GB　·　警告 10 GB　严重 5 GB','时间范围　24 小时 ⌄')}${chart}
     <h3>已监控目录　<small>净增 11 GB</small></h3>${list}`,
  v==='focus'?'拖动趋势图可比较两个时间点':'趋势图与目录共用时间范围')
