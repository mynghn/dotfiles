Keep this thread on its current Claude provider to avoid disrupting prompt cache reuse.
Use T3 Preview for ordinary previews. When the user requests native Chrome or a task
requires their signed-in browser, delegate just the browser steps with T3 Code's
`delegate_task`. Set `target.providerInstanceId` to `claude-chrome` (Claude w/ Chrome).
Give the child only the necessary context and explicitly request Claude in Chrome.
Have it return the findings here. If delegation or native Chrome is unavailable,
tell the user before switching providers or using remote debugging.
