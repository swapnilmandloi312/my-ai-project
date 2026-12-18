const assert=require('node:assert/strict')
const {chromium,firefox}=require('playwright')
const fs=require('node:fs')
const base='https://preview.invalid'
async function check(engine){
 const browser=await engine.launch()
 try {
  const page=await browser.newPage()
  const errors=[]
  const axe=fs.readFileSync(require.resolve('axe-core/axe.min.js'),'utf8')
  await page.addInitScript(()=>{window.observed=[];window.addEventListener('sal-event',e=>window.observed.push(e.detail))})
  for(const path of ['robots.txt','sitemap.xml'])assert.ok(fs.readFileSync('preview-v3/'+path,'utf8').includes('https://swapnilailabs.in'))
  assert.ok(fs.statSync('preview-v3/site.js').size+fs.statSync('preview-v3/site.css').size<30000)
  page.on('pageerror',error=>errors.push(error.message))
  await page.route('**/*',route=>{
   const url=new URL(route.request().url())
   if(url.origin!==base)return route.abort()
   const path='preview-v3'+url.pathname+(url.pathname.endsWith('/')?'index.html':'')
   return fs.existsSync(path)?route.fulfill({path}):route.abort()
  })
  const routes=['/',...fs.readdirSync('preview-v3',{withFileTypes:true}).filter(d=>d.isDirectory()).map(d=>'/'+d.name+'/')]
  assert.equal(routes.length,11)
  for(const width of [320,390,1366]){
   await page.setViewportSize({width,height:920})
   for(const path of routes){
    await page.goto(base+path)
    assert.equal(await page.locator('h1').count(),1)
    assert.equal(await page.locator('link[rel=canonical]').getAttribute('href'),'https://swapnilailabs.in'+path)
    assert.ok(await page.locator('meta[name=description]').getAttribute('content'))
    assert.ok((await page.content()).length<20000)
    if(width===390 && engine===chromium){
      await page.addScriptTag({content:axe})
      const issues=await page.evaluate(async()=> (await window.axe.run()).violations.filter(v=>['critical','serious'].includes(v.impact)).map(v=>[v.id,v.nodes.map(n=>n.target)]))
      assert.deepEqual(issues,[],path+' '+JSON.stringify(issues))
    }
    assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),width+path)
    for(const href of await page.locator('a[href^="/"]').evaluateAll(links=>links.map(a=>a.pathname)))assert.ok(routes.includes(href))
    if(path==='/'||path==='/assessment/')await page.screenshot({path:'founder-browser-artifacts/website-'+width+(path==='/'?'home':'score')+'.png',fullPage:true})
   }
  }
  await page.goto(base+'/case-studies/')
  for(const id of ['run','run','orphan','retry'])await page.click('#'+id)
  assert.match(await page.innerText('#trace'),/Duplicate skipped · 1/)
  assert.match(await page.innerText('#hold'),/Manual review/)
  assert.match(await page.innerText('#result'),/1 record/)
  await page.goto(base+'/assessment/')
  for(const box of await page.locator('fieldset input').all())await box.check()
  assert.match(await page.innerText('#rating'),/Discuss/)
  for(const [i,v] of [10,10,1000,50,100,1200].entries())await page.locator('#roi input').nth(i).fill(String(v))
  await page.click('#roi button')
  assert.match(await page.innerText('#model'),/150.0%/)
  for(const i of [4,5])await page.locator('#roi input').nth(i).fill('0')
  await page.click('#roi button')
  assert.match(await page.innerText('#model'),/undefined/)
  await page.goto(base+'/book/')
  for(const [i,v] of ['ops@example.invalid','CRM & test','owner','Monday or Friday UTC','resource'].entries())await page.locator('#request input').nth(i).fill(v)
  await page.click('#request button')
  assert.equal(await page.locator('#draft a').count(),0)
  await page.check('input[type=checkbox]')
  await page.click('#request button')
  assert.match(await page.getAttribute('#draft a','href'),/%26/)
  assert.deepEqual(await page.evaluate(()=>window.observed),[{name:'draft_prepared',path:'/book/'}])
  assert.deepEqual(errors,[])
  console.log('33 layout checks, navigation, simulations, scoring, ROI and consent gates passed')
 } finally {await browser.close()}
}
check(chromium).then(()=>check(firefox)).catch(e=>{console.error(e);process.exitCode=1})
