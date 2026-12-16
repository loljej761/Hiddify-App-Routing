const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const crypto = require('node:crypto');
async function run(engine) {
const event = () => ({addListener(f){this.run=f;}});
const tabs = {onActivated:event(), onRemoved:event(), onUpdated:event(), query:async()=>[
  {id:1,status:'complete',title:'synthetic-title-secret',url:'https://example.org/private?secret=1'},
  {id:2,incognito:true,url:'https://private.test'},
  {id:3,url:'http://127.0.0.1'},
]};
const webRequest={onCompleted:event(),onErrorOccurred:event()};
const browser={tabs,webRequest,scripting:{executeScript:async()=>[{result:['example.org','static.test']}]},
runtime:{onStartup:event()},action:{onClicked:event()},alarms:{onAlarm:event(),create(){}}};
let pair = crypto.randomBytes(32).toString('base64');
browser.storage={local:{get:async()=>({pair})},onChanged:event()};
browser.runtime.onInstalled=event();
browser.runtime.onMessage=event();
let socket;
const sent=[];
class WS { constructor(){socket=this;this.readyState=1;} send(msg){sent.push(msg);} close(){this.readyState=3;} }
const context={[engine]:browser,clearTimeout,clearInterval,WebSocket:WS,crypto:crypto.webcrypto,URL,TextEncoder,btoa,setTimeout,setInterval:()=>0};
vm.runInNewContext(fs.readFileSync('extensions/chromium/tabs.js','utf8'),context);

 await new Promise(resolve=>setImmediate(resolve));
 socket.onopen();
 const nonce=sent.shift();
 const proof=crypto.createHmac('sha256',pair).update('app '+nonce+' abc').digest('base64');
 await socket.onmessage({data:'abc '+proof});
 await new Promise(resolve=>setImmediate(resolve));
 const fail=(id,url,error)=>webRequest.onErrorOccurred.run({tabId:id,url,error});
 fail(1,'https://cdn.test/?token=hidden','net::ERR_CONNECTION_RESET');
 fail(1,'https://ads.test','net::ERR_BLOCKED_BY_CLIENT');
 webRequest.onErrorOccurred.run({incognito:true,tabId:1,url:'https://incognito.test',error:'net::ERR_TIMED_OUT'});
 fail(2,'https://leak.test','net::ERR_TIMED_OUT');
 await new Promise(resolve=>setTimeout(resolve,480));
 assert.deepEqual(JSON.parse(sent.at(-1)),[{host:'example.org',deps:[['static.test',false],['cdn.test',true]]}]);
 webRequest.onCompleted.run({tabId:1,url:'https://cdn.test/',statusCode:200});
 await new Promise(resolve=>setTimeout(resolve,480));
 assert.equal(JSON.parse(sent.at(-1))[0].deps[1][1],false);
 tabs.onRemoved.run(1);
 await new Promise(resolve=>setTimeout(resolve,480));
 assert.equal(sent.at(-1),'[]');
 const first=socket;
 first.onclose();
 await browser.alarms.onAlarm.run();
 assert.notEqual(socket,first);
 socket.onopen();
 const nextNonce=sent.at(-1);
 const nextProof=crypto.createHmac('sha256',pair).update('app '+nextNonce+' abc').digest('base64');
 await socket.onmessage({data:'abc '+nextProof});
 await new Promise(resolve=>setTimeout(resolve,480));
 const snapshot=JSON.parse(sent.at(-1));
 assert.equal(snapshot[0].host,'example.org');
 assert.equal(JSON.stringify(sent).includes('synthetic-title-secret'),false);
 assert.equal(JSON.stringify(sent).includes('/private'),false);
 assert.equal(JSON.stringify(sent).includes('secret=1'),false);
 assert.equal(JSON.stringify(sent).includes('token=hidden'),false);
 const before=sent.length;
 pair=undefined;
 browser.storage.onChanged.run({pair:{oldValue:'redacted'}},'local');
 assert.equal(socket.readyState,3);
 assert.equal(vm.runInNewContext('pages.size',context),0);
 await browser.alarms.onAlarm.run();
 fail(1,'https://ignored.test','net::ERR_CONNECTION_RESET');
 await new Promise(resolve=>setTimeout(resolve,450));
 assert.equal(sent.length,before);
 return snapshot;
}
(async()=>{
 const [chromeRows,firefoxRows]=await Promise.all(['chrome','browser'].map(run));
 assert.deepEqual(chromeRows,firefoxRows);
 console.log('Both API mocks passed privacy, pairing, revocation and reconnection');
})().catch(err=>{console.error(err); process.exitCode=1;});
