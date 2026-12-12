const $ = selector => document.querySelector(selector)
const theme = $('#theme')
const root = document.documentElement
function labelTheme(){
  const target = root.dataset.theme === 'dark' ? 'light' : 'dark'
  theme.title = 'Switch to '+target+' theme'
  theme.setAttribute('aria-label',theme.title)
}
labelTheme()
theme.onclick = () => {
  root.dataset.theme = root.dataset.theme === 'dark' ? 'light' : 'dark'
  labelTheme()
  try { localStorage.setItem('parlance.docs.theme',root.dataset.theme) } catch {}
}
const menu = $('#menu')
function revealChapter(){
  const nav = $('#nav')
  const active = nav.querySelector('[aria-current]')
  if(active && active.offsetTop+active.offsetHeight>nav.clientHeight)
    nav.scrollTop = active.offsetTop-nav.clientHeight/2
}
revealChapter()
menu.onclick = () => {
  menu.setAttribute('aria-expanded', $('#nav').classList.toggle('open'))
  revealChapter()
}
const dialog = $('dialog')
const input = $('input')
const results = $('#results')
function search(){
  const query = input.value.toLowerCase().trim()
  results.replaceChildren()
  for (const page of docs){
    const pos = page.text.toLowerCase().indexOf(query)
    if(pos<0) continue
    const a = document.createElement('a')
    a.href = page.id+'.html'
    a.textContent = page.title
    const snippet = document.createElement('small')
    snippet.textContent = page.text.slice(Math.max(page.title.length+3,pos-34),pos+92).replace(/[`#*]/g,'')
    a.append(snippet)
    results.append(a)
  }
  if(!results.childElementCount) results.textContent = 'No matches. Try “state”, “call” or “target”.'
}
$('#find').onclick = () => { input.value=''; search(); dialog.showModal(); input.focus() }
input.oninput = search
input.onkeydown = e => {
  if(e.key==='Enter'){ e.preventDefault(); results.querySelector('a')?.click() }
}
document.onkeydown = e => {
  if(dialog.open || e.target.matches('textarea, input, select')) return
  if(e.key==='Escape' && $('#nav').classList.contains('open')) menu.click()
  if(e.key==='/' || ((e.metaKey || e.ctrlKey) && e.key==='k')){
    e.preventDefault()
    $('#find').click()
  }
}
for(const block of document.querySelectorAll('pre')){
  const code = block.querySelector('code')
  block.dataset.language = code.className.endsWith('dart')?'Dart':'Terminal'
  const copy = document.createElement('button')
  copy.textContent = 'Copy'
  copy.onclick = async () => {
    try { await navigator.clipboard.writeText(code.textContent); copy.textContent='Copied' }
    catch { window.getSelection().selectAllChildren(code); copy.textContent='Selected' }
    setTimeout(()=>copy.textContent='Copy',1600)
  }
  block.append(copy)
}
const links = [...document.querySelectorAll('aside a[href^="#"]')]
function highlight(){
  const visible = links.filter(a=>$(a.hash).getBoundingClientRect().top<=120)
  for(const a of links) a.classList.toggle('active',a===visible.at(-1))
}
window.addEventListener('scroll',highlight,{passive:true})
highlight()

// Only Dart publishes state, command results, policy status and journal events.
if ($('#demo')) {
  const lab = $('#lab')
  const controls = document.querySelectorAll('#toggle, #lab select, #lab .actions button')
  const setBusy = busy => controls.forEach(el => {el.disabled = busy})
  const failure = message => {
    $('#failure').hidden = false
    $('#failure').textContent = 'Could not run Parlance. '+message
    setBusy(true)
  }
  window.lampUI = {
    failure,
    state(on){
      $('#demo').classList.toggle('off',!on)
      $('output').textContent = String(on)
      $('#toggle').textContent = on?'Turn off':'Turn on'
      $('#call').textContent = 'await lamp.setPower(enabled: '+!on+');'
    },
    entry(number,kind,word,by,detail){
      if(!lab) return
      const row = document.createElement('li')
      row.dataset.kind = kind
      const label = document.createElement('strong')
      label.textContent = '#'+number+' '+kind
      const message = document.createElement('code')
      message.textContent = word+' · '+by+(detail?' · '+detail:'')
      row.append(label,message)
      const list = $('#journal')
      list.append(row)
      if(list.children.length>60) list.firstChild.remove()
      list.scrollTop = list.scrollHeight
    },
    ready(run){
      clearTimeout(timeout)
      async function invoke(action){
        setBusy(true)
        try {
          const result = await run($('#caller')?.value==='bob', $('#policy')?.value==='residents',
            action,$('#params')?.value??'')
          if(action==='status') $('#status').textContent = result
          else if(lab) {
            $('#reply').textContent = result
            $('#reply').classList.toggle('refused',result!=='done')
            $('#feedback').textContent = action==='json'?result:''
          }
          else if(result!=='done') throw Error(result)
          setBusy(false)
        } catch(error){failure(error.message)}
      }
      $('#toggle').onclick = () => invoke('toggle')
      if(!lab){setBusy(false);return}
      $('#send').onclick = () => invoke('json')
      $('#caller').onchange = $('#policy').onchange = () => invoke('status')
      $('#sample').onclick = () => {$('#params').value = '{"enabled": "yes"}'}
      $('#restore').onclick = () => {$('#params').value = $('#params').defaultValue}
      $('#clear').onclick = () => $('#journal').replaceChildren()
      invoke('status')
    }
  }
  const timeout = setTimeout(()=>failure('Reload the page to retry.'),20000)
}
