SCREENS.editor = v => frame(`<section>
  ${v==='focus'?'<h3>新建清理方案</h3>':line('自定义方案　/　新建','表单　 |　 TOML')}
  ${item('名称','输入方案名称')}${item('说明','描述清理影响')}
  <h4>Shell 命令</h4><div class="code">输入命令…</div>
  ${item('目标路径','添加目录 ＋')}${item('风险','谨慎 ⌄')}
  <div class="anchor">保存后仍需检查命令${pin('保存不会触发执行')}</div>
  <footer>取消　　 ${button('保存方案')}</footer></section>`,'dialog','方案编辑器')
