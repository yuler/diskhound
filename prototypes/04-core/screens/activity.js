SCREENS.mainActivity = v => page(v,3,`${line('⌕　搜索活动','90 天 ⌄　 筛选 ⌄')}
  <h3>今天</h3>${item('6 小时前　 可用空间骤降','−8 GB',true)}
  ${v==='focus' ? '<h3>DerivedData 增长最多</h3>'+line('观察到增长 8 GB',button('检查目录'))
    : chart+line('关联目录　 DerivedData','在目录中查看 ›')}
  <h3>昨天</h3>${item('清理成功　 缓存','实测 +3 GB ›')}`,
  v==='focus'?'只展开当前事件的下一步':'在时间线上定位事件，按类型和结果筛选')
