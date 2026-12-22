function access(folder,title,reason,steps,action) {
  const {name,path}=state.dirs.find(dir=>dir.name===folder)
  return shell('settings',`<div class="key-backdrop">
    <div class="key-sheet access">
      <h2>${icon('folder')}${title}</h2>
      <small class="dir-path">${path}</small>
      <p>${reason}</p>
      <ol>${steps.map(step=>`<li>${step}</li>`).join('')}</ol>
      <p>跳过后不统计“${name}”，其他目录照常监控。</p>
      <footer>${btn('skip','暂时跳过')}${btn('allow',action,'primary')}</footer>
    </div>
  </div>`)
}
SCREENS.request=()=>access('下载','允许访问“下载”吗？',
  'Diskhound 需要读取文件大小来统计目录占用和增长。监控不会移动或删除文件。',
  ['点“继续”，在 macOS 提示中选择“允许”。','稍后可在「设置 → 目录」重新授权。'],'继续')
SCREENS.denied=()=>access('桌面','“桌面”访问已关闭',
  '当前无法统计桌面大小。你可以只为 Diskhound 开启桌面访问。',
  ['打开「系统设置 → 隐私与安全性 → 文件与文件夹」。','展开 Diskhound，开启“桌面文件夹”。','返回 Diskhound，点“扫描”重试。'],'打开系统设置')
SCREENS.trash=()=>access('废纸篓','暂时无法读取废纸篓',
  '如果 macOS 要求完全磁盘访问权限，这项权限的范围会超出废纸篓。你可以跳过。',
  ['如愿意授权，打开「系统设置 → 隐私与安全性 → 完全磁盘访问权限」。','开启 Diskhound，按系统提示重新打开应用，再次扫描。'],'打开系统设置')
