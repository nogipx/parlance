import {chromium} from 'playwright-core'
import {readdirSync,existsSync,readFileSync} from 'node:fs'
import {pathToFileURL} from 'node:url'
import assert from 'node:assert/strict'
// Keep the runnable owner and vocabulary in sync with the tutorial.
const tutorial = readFileSync('pages/quickstart.md','utf8')
for (const name of ['lamp.dart','main.dart']){
  const code = readFileSync('../packages/parlance/example/lamp/'+name,'utf8')
  assert(tutorial.includes(code.replace("import 'lamp.dart'", "import 'package:lamp_demo/lamp.dart'")),name)
}
// Each tutorial excerpt must occur in a runnable source or test.
const example = '../examples/field_notes/'
const normalize = s => s.trim().split('\n').map(line=>line.trim()).join('\n')
const sources = ['lib','bin','test'].flatMap(dir=>readdirSync(example+dir)
  .filter(name=>name.endsWith('.dart')&&!name.endsWith('.g.dart'))
  .map(name=>example+dir+'/'+name))
sources.push('../examples/guests/notes_words/lib/notes_words.dart')
const ownerTests = '../packages/parlance/test/owners/'
const ownerCode = readdirSync(ownerTests).filter(name=>name.endsWith('_test.dart'))
  .map(name=>normalize(readFileSync(ownerTests+name,'utf8')))
const code = sources.map(path=>normalize(readFileSync(path,'utf8')))
for(const name of ['hooks','fieldnotes','model','owners','flutter','automation','tracing','validation','versioning','mismatches','releases']){
  const chapter = readFileSync('pages/'+name+'.md','utf8')
  for(const [,sample] of chapter.matchAll(/```dart\n([\s\S]*?)```/g)){
    assert((name==='hooks'?ownerCode:code).some(file=>file.includes(normalize(sample))),name+' excerpt changed: '+sample)
  }
}
for (const name of readdirSync('pages').filter(file=>file.endsWith('.md'))){
  const chapter = readFileSync('pages/'+name,'utf8')
  for (const [,path] of chapter.matchAll(/github\.com\/nogipx\/parlance\/(?:blob|tree)\/main\/([^#)]+)/g))
    assert(existsSync('../'+path),name+' missing repository path: '+path)
}
const streamVocabulary = readFileSync('../packages/parlance/example/streams/words.dart','utf8')
const streamGuide = readFileSync('pages/streams.md','utf8')
const declaration = streamGuide.match(/```dart\n([\s\S]*?)```/)[1]
assert(streamVocabulary.includes(declaration),'stream vocabulary changed')
const browser = await chromium.launch({channel:'chrome'})
try {
  const page = await browser.newPage()
  const theme = () => page.evaluate(()=>getComputedStyle(document.documentElement).colorScheme)
  const errors = []
  page.on('pageerror', e => errors.push(e.message))
  const files = readdirSync('dist').filter(name=>name.endsWith('.html'))
  for (const width of [1440,390]){
    await page.setViewportSize({width,height:920})
    for (const name of files){
      await page.goto(pathToFileURL('dist/'+name).href)
      await page.evaluate(()=>document.fonts.ready)
      assert.equal(await theme(),'dark',name)
      await page.click('#theme')
      assert.equal(await theme(),'light',name)
      if(name==='quickstart.html'){
        await page.reload()
        assert.equal(await theme(),'light','remember theme on reload')
      }
      await page.click('#theme')
      assert.equal(await theme(),'dark',name)
      if(name==='quickstart.html' && process.env.PREVIEW)
        await page.screenshot({path:process.env.PREVIEW+'guide'+width+'.png'})
      assert(await page.locator('.brand img').evaluate(img=>img.complete && img.naturalWidth>0),'logo failed to load')
      const broken = await page.evaluate(()=>[...document.links].map(a=>a.getAttribute('href')).filter(h=>h.startsWith('#')&&!document.getElementById(h.slice(1))))
      assert.deepEqual(broken,[],name)
      for (const href of await page.locator('a').evaluateAll(as=>as.map(a=>a.getAttribute('href')))){
        if(!/^(https:|#)/.test(href)) assert(existsSync('dist/'+href),href)
      }
      assert(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),name+' overflow at '+width)
      if(name==='playground.html'){
        const idle = async () => page.waitForSelector('#send:enabled',{timeout:5000})
        const press = async id => {await page.click('#'+id); await idle()}
        const select = async (id,value)=>{await page.selectOption('#'+id,value);await idle()}
        const writes = () => page.locator('[data-kind=write]').count()
        await idle()
        await press('send')
        assert.equal(await page.textContent('output'),'true')
        assert.equal(await writes(),1)
        await press('send')
        assert.equal(await writes(),1)
        await select('caller','bob')
        await press('toggle')
        assert.match(await page.textContent('#reply'),/notPermitted/)
        assert.equal(await page.textContent('output'),'true')
        await select('policy','all')
        await press('toggle')
        assert.equal(await page.textContent('output'),'false')
        assert.equal(await writes(),2)
        assert.match(await page.textContent('#journal'),/guest\/bob/)
        if(process.env.PREVIEW) await page.screenshot({path:process.env.PREVIEW+'lab'+width+'.png',fullPage:true})
        await press('sample')
        await press('send')
        assert.match(await page.textContent('#reply'),/invalidParams/)
        await press('restore')
        await press('send')
        assert.equal(await page.textContent('output'),'true')
        await press('clear')
        assert.equal(await writes(),0)
      }
      if(name==='index.html'){
        if(process.env.PREVIEW) await page.screenshot({path:process.env.PREVIEW+width+'.png'})
        await page.waitForSelector('#toggle:enabled')
        assert.equal(await page.textContent('output'),'false')
        await page.click('#toggle')
        await page.waitForSelector('#toggle:enabled')
        assert.equal(await page.textContent('output'),'true')
        await page.click('#toggle')
        await page.waitForSelector('#toggle:enabled')
        assert.equal(await page.textContent('output'),'false')
        if(width<800){await page.click('#menu'); await page.click('nav a[href="state.html"]'); await page.waitForURL('**/state.html'); await page.click('#find')}
        else await page.keyboard.press('/')
        await page.fill('input','WordMismatch')
        assert(await page.locator('#results a[href="mismatches.html"]').count())
        await page.fill('input','CallTimedOut')
        await page.keyboard.press('Enter')
        await page.waitForURL('**/outcomes.html')
      }
    }
  }
  assert.deepEqual(errors,[])
  console.log('Verified navigation, search, lamp and layout on '+files.length+' pages at both widths.')
} finally { await browser.close() }
