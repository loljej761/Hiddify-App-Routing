# From the project root, run with Python, playwright, websockets and Playwright Chromium.
# Set MATRIX_CHROMIUM to a dedicated Chromium binary to override Playwright's default.
import asyncio,base64,os,hmac,shutil,tempfile
from pathlib import Path

from websockets.asyncio.server import serve
from playwright.async_api import async_playwright
async def main():
 key=base64.b64encode(os.urandom(32))
 def mac(s):return base64.b64encode(hmac.digest(key,s.encode(),'sha256')).decode()
 seen=[]
 async def bridge(ws):
  try:
   n=await ws.recv()
   await ws.send('challenge '+mac('app '+n+' challenge'))
   if await ws.recv()!=mac('browser '+n+' challenge'):return
   seen.append('ok')
   async for m in ws:
    if m!='ping':seen.append(m)
  except Exception:pass
 async with serve(bridge,'127.0.0.1',0) as srv,async_playwright() as pw:
  with tempfile.TemporaryDirectory() as tmp:
   ext=Path(tmp)/'extension'
   shutil.copytree('extensions/chromium',ext)
   f=ext/'tabs.js'
   f.write_text(f.read_text(encoding='utf8').replace(':39761/',':'+str(srv.sockets[0].getsockname()[1])+'/'),encoding='utf8')
   for run in range(2):
    ctx=await pw.chromium.launch_persistent_context(str(Path(tmp)/'profile'),executable_path=os.environ.get('MATRIX_CHROMIUM',pw.chromium.executable_path),headless=True,args=[f'--disable-extensions-except={ext}',f'--load-extension={ext}','--disable-background-networking'])
    try:
     print('VERSION',ctx.browser.version,flush=True)
     sw=ctx.service_workers[0] if ctx.service_workers else await ctx.wait_for_event('serviceworker',timeout=8000)
     page=await ctx.new_page()
     await page.goto(sw.url.replace('tabs.js','setup.html'))
     page.set_default_timeout(8500)
     async def pair(k):
      await page.locator('#file').set_input_files({'name':'pair.key','mimeType':'text/plain','buffer':k})
     if run==0:
      await pair(base64.b64encode(os.urandom(32)))
      await page.wait_for_timeout(1200)
      assert not seen
      await pair(key)
     await page.get_by_text('Подключено.',exact=False).first.wait_for()
     assert seen.count('ok')>=run+1
     if run==0:
      tab=await ctx.new_page()
      await tab.route('**/*',lambda route:route.fulfill(body='<body>sample</body>',content_type='text/html'))
      await tab.goto('https://example.org/private?hidden=1')
      await page.wait_for_timeout(1200)
      assert 'example.org' in str(seen) and 'hidden' not in str(seen)
     else:
      await page.locator('#off').click()
      await page.get_by_text('Браузер ещё не подключён.').wait_for()
      assert await page.evaluate("async()=>!(await chrome.storage.local.get('pair')).pair")
      print('DISCONNECTED',flush=True)
      count=seen.count('ok')
      await pair(key)
      await page.get_by_text('Подключено.',exact=False).first.wait_for()
      assert seen.count('ok')>count
      print('RESTORED',flush=True)
     print('PASS',run,flush=True)
    finally:await ctx.close()
asyncio.run(main())
