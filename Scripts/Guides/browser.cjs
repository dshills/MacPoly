// Optional end-to-end check. Run from the project root with Playwright and Chrome.
const {chromium} = require('playwright');
const assert = require('node:assert/strict');
const {pathToFileURL} = require('node:url');

(async()=>{
  const browser = await chromium.launch({channel:'chrome',headless:true});
  try {
    const p=await browser.newPage({viewport:{width:1220,height:900}});
    const errors=[];
    p.on('pageerror',e=>errors.push(e.message));
    p.on('requestfailed',r=>{if(r.failure().errorText!=='net::ERR_ABORTED') errors.push(r.url())});
    await p.goto(pathToFileURL('output/web/index.html').href);
    await p.screenshot({path:'.build/studio-desktop.jpg'});
    const search=p.getByRole('searchbox');
    await search.fill('no-such-lesson');
    assert.match(await p.locator('#results').innerText(),/No matches/);
    await search.fill('Follow a wingbeat');
    await search.press('Enter');
    await p.waitForURL('**/academy-hummingbird.html');
    assert.equal(await p.locator('article img').evaluate(m=>m.naturalWidth),1500);
    await p.getByText('Focus controls',{exact:true}).click();
    await p.waitForURL('**/HELP.html#frame-a-shot-with-a-camera');
    assert(await p.locator(':target').count());
    await p.setViewportSize({width:375,height:812});
    const fits=()=>p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth);
    assert(await fits());
    await p.getByRole('navigation').getByText('Academy').click();
    await p.getByText('Redirect a marble',{exact:true}).click();
    await p.waitForURL('**/academy-marbles.html');
    await p.screenshot({path:'.build/studio-phone.jpg'});
    assert(await fits());
    await p.getByRole('navigation').getByText('Gallery').click();
    const visible=()=>p.locator('article:visible').count();
    const total=await visible();
    await p.locator('[name=level]').selectOption('Intermediate');
    await p.locator('[name=subject]').selectOption('Wildlife');
    await p.locator('[name=skill]').selectOption('Animation');
    await search.fill('hover');
    await p.locator('[type=checkbox]').check();
    assert.equal(await visible(),1);
    await p.locator('details:visible summary').click();
    assert((await p.locator('details:visible').innerText()).includes('bill'));
    const video=p.locator('video:visible');
    await video.evaluate(m=>m.play());
    await p.waitForFunction(()=>document.querySelector('article:not([hidden]) video').currentTime>0);
    assert(await fits());
    await p.locator('button').click();
    await p.waitForFunction(()=>document.querySelectorAll('article[hidden]').length===0);
    assert.equal(await visible(),total);
    await p.getByText('Studio guide',{exact:true}).click();
    await p.waitForURL('**/index.html');
    assert.deepEqual(errors,[]);
    console.log('Desktop and phone passed: search, lesson, deep link, filters, playback, reset and return.');
  } finally { await browser.close() }
})().catch(e=>{console.error(e);process.exitCode=1});
