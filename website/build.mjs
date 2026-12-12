import {readFileSync as read, writeFileSync as write, copyFileSync as copy, mkdirSync,cpSync} from 'node:fs'
import {execFileSync} from 'node:child_process'
import MarkdownIt from 'markdown-it'
import hljs from 'highlight.js/lib/core'
import dart from 'highlight.js/lib/languages/dart'
import bash from 'highlight.js/lib/languages/bash'

const groups = {
  'Get started': ['index','playground','quickstart','concepts'],
  'Word contracts': ['words','validation','versioning','mismatches','releases'],
  'Guides': ['state','hooks','access','remote','streams','testing','diagnostics'],
  'Build Field Notes': ['fieldnotes','model','owners','flutter','automation','tracing'],
  'Reference': ['outcomes','packages']
}
const source = path => read(path,'utf8')
const version = source('../packages/parlance/pubspec.yaml').match(/^version: (.+)/m)[1]
const repo = 'https://github.com/nogipx/parlance'
hljs.registerLanguage('dart',dart)
hljs.registerLanguage('bash',bash)
const md = new MarkdownIt({highlight: (text,lang) => hljs.highlight(text,{language:lang}).value})
md.renderer.rules.link_open = (tokens,i,options,env,self) => {
  const token = tokens[i]
  const href = token.attrGet('href')
  if (/^[a-z]+[.]md$/.test(href)) token.attrSet('href',href.slice(0,-3)+'.html')
  // The repository links to the runnable project. The site hosts its web build.
  if (href==='../../examples/field_notes/') token.attrSet('href','field-notes/index.html')
  return self.renderToken(tokens,i,options)
}
md.renderer.rules.heading_open = (tokens,i,options,env) => {
  const tag = tokens[i].tag
  if(tag==='h1') return '<h1>'
  const name = tokens[i+1].content
  const id = name.toLowerCase().replace(/[^a-z0-9]+/g,'-').replace(/-$/,'')
  if(tag==='h2') env.sections.push({name,id})
  return '<'+tag+' id="'+id+'">'
}
const pages = Object.entries(groups).flatMap(([group,ids])=>ids.map(id=>{
  const raw = source('pages/'+id+'.md')
  const sections = []
  const body = md.render(raw,{sections})
    .replace('<p>[lamp]</p>',source('assets/lamp.html'))
    .replace('<p>[controls]</p>',source('assets/controls.html'))
  return {group,id,title:raw.split('\n')[0].slice(2),summary:raw.split('\n')[2],body,sections,
    text:raw.replace(/\s+/g,' ')}
}))
mkdirSync('dist',{recursive:true})
mkdirSync('build',{recursive:true})
const lamp = '../packages/parlance/example/lamp/'
execFileSync('fvm',['dart','compile','js','-O2','--no-source-maps',
  lamp+'playground.dart','-o','build/playground.js'],{stdio:'inherit'})
copy('build/playground.js','dist/playground.js')
const example = '../examples/field_notes'
execFileSync('fvm',['flutter','build','web','--no-pub','--no-web-resources-cdn','--no-wasm-dry-run'],
  {cwd:example,stdio:'inherit'})
cpSync(example+'/build/web','dist/field-notes',{recursive:true})
const app = 'dist/field-notes/index.html'
write(app,source(app).replace('<base href="/">','<base href="./">'))
// Combine both vector originals into one portable logo with no external fonts.
const artwork = file => source(file)
  .replace(/^[\s\S]*?<\/title>/,'').replace(/<\/svg>\s*$/,'')
const signature = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 596 144">
  <title>Parlance</title>
  <g transform="translate(0 4) scale(1.36)">${artwork('assets/mark.svg')}</g>
  <g transform="translate(164 29)">${artwork('assets/wordmark.svg')}</g>
</svg>`
write('dist/parlance.svg',signature)
for(const file of ['style.css','app.js','mark.svg','wordmark.svg']) copy('assets/'+file,'dist/'+file)
for(const [pkg,file] of [['@fontsource-variable/inter','inter-latin-wght-normal'],['@fontsource/ibm-plex-mono','ibm-plex-mono-latin-400-normal']]){
  copy('node_modules/'+pkg+'/files/'+file+'.woff2','dist/'+file+'.woff2')
  copy('node_modules/'+pkg+'/LICENSE','dist/'+file+'.txt')
}
write('dist/search.js','const docs = '+JSON.stringify(pages.map(({id,title,text})=>({id,title,text}))))
for(const [i,page] of pages.entries()){
  const {id,title,body,sections,summary,group} = page
  const nav = Object.keys(groups).map(g=>`<h3>${g}</h3>`+pages.filter(p=>p.group===g).map(p=>`<a href="${p.id}.html" ${p.id===id?'aria-current="page"':''}>${p.title}</a>`).join('')).join('')
  const step = (p,label)=>p?`<a rel="${label==="Next"?"next":"prev"}" href="${p.id}.html"><small>${label}</small>${p.title}</a>`:''
  write('dist/'+id+'.html',`<!doctype html>
<html lang="en" data-theme="dark"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>${title} · Parlance</title><meta name="description" content="${md.utils.escapeHtml(summary)}">
<script>
try {
  if (localStorage.getItem('parlance.docs.theme') === 'light') document.documentElement.dataset.theme = 'light'
} catch {}
</script>
<link rel="icon" href="mark.svg?v=02a"><link rel="stylesheet" href="style.css">
<script defer src="search.js"></script><script defer src="app.js"></script>
${body.includes('id="demo"')?'<script defer src="playground.js"></script>':''}</head>
<body><a href="#main" class="skip">Skip to content</a>
<header><div class="bar">
<button id="menu" aria-label="Toggle navigation" aria-expanded="false" aria-controls="nav">☰</button>
<a class="brand" href="index.html"><img src="parlance.svg?v=02a" width="149" height="36" alt="Parlance"></a>
<a class="version" href="${repo}/blob/main/packages/parlance/CHANGELOG.md">v${version}</a>
<button id="find"><svg viewBox="0 0 24 24" width="19" fill="none" stroke="currentColor" stroke-width="2"><circle cx="10" cy="10" r="7"/><path d="m15 15 6 6"/></svg> Search docs <kbd>/</kbd></button>
<a class="ext" href="playground.html">Playground</a><a class="ext" href="https://pub.dev/packages/parlance">pub.dev ↗</a><a class="ext" href="${repo}">GitHub ↗</a>
<button id="theme" aria-label="Switch to light theme">
<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" aria-hidden="true">
<g class="sun"><circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5"/></g>
<path class="moon" d="M20.5 14A9 9 0 0 1 10 3.5 9 9 0 1 0 20.5 14Z"/>
</svg></button>
</div></header>
<div class="layout"><nav id="nav" aria-label="Documentation">${nav}<a class="mobile" href="${repo}">GitHub ↗</a></nav>
<main id="main"><div class="crumb">${group} <span>/</span> ${title}</div><article>${body}</article>
<footer>${step(pages[i-1],'Previous')}${step(pages[i+1],'Next')}</footer></main>
<aside><h3>On this page</h3>${sections.map(s=>`<a href="#${s.id}">${s.name}</a>`).join('')}
<a class="edit" href="${repo}/blob/main/website/pages/${id}.md">View source ↗</a></aside></div>
<dialog aria-label="Search documentation"><form method="dialog"><input autofocus type="search" placeholder="Search pages and code…" aria-label="Search pages and code"><button>Close</button></form><div id="results"></div></dialog>
</body></html>`)
}
console.log('Built '+pages.length+' pages for Parlance '+version)
