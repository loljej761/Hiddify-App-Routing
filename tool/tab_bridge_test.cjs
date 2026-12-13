const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const crypto = require('node:crypto');
const event = () => ({addListener(f){this.run=f;}});
const tabs = {onActivated:event(), onRemoved:event(), onUpdated:event(), query:async()=>[
  {id:1,status:'complete',url:'https://example.org/private?secret=1'},
  {id:2,incognito:true,url:'https://private.test'},
  {id:3,url:'http://127.0.0.1'},
]};
const webRequest={onCompleted:event(),onErrorOccurred:event()};
const browser={tabs,webRequest,scripting:{executeScript:async()=>[{result:['example.org','static.test']}]},
runtime:{onStartup:event()},action:{onClicked:event()},alarms:{onAlarm:event(),create(){}}};
let socket;
const sent=[];
class WS { constructor(){socket=this;this.readyState=1;} send(msg){sent.push(msg);} close(){this.readyState=3;} }
const context={browser,WebSocket:WS,crypto:crypto.webcrypto,URL,TextEncoder,btoa,setTimeout,setInterval:()=>0};
vm.runInNewContext(fs.readFileSync('assets/browser/tabs.js','utf8'),context);
(async()=>{
 socket.onopen();
 const nonce=sent.shift();
 const proof=crypto.createHmac('sha256','__LOCAL_KEY__').update('app '+nonce+' abc').digest('base64');
 await socket.onmessage({data:'abc '+proof});
 await new Promise(resolve=>setImmediate(resolve));
 const fail=(id,url,error)=>webRequest.onErrorOccurred.run({tabId:id,url,error});
 fail(1,'https://cdn.test/?token=hidden','net::ERR_CONNECTION_RESET');
 fail(1,'https://ads.test','net::ERR_BLOCKED_BY_CLIENT');
 fail(2,'https://leak.test','net::ERR_TIMED_OUT');
 await new Promise(resolve=>setTimeout(resolve,480));
 assert.deepEqual(JSON.parse(sent.at(-1)),[{host:'example.org',deps:[['static.test',false],['cdn.test',true]]}]);
 webRequest.onCompleted.run({tabId:1,url:'https://cdn.test/',statusCode:200});
 await new Promise(resolve=>setTimeout(resolve,480));
 assert.equal(JSON.parse(sent.at(-1))[0].deps[1][1],false);
 tabs.onRemoved.run(1);
 await new Promise(resolve=>setTimeout(resolve,480));
 assert.equal(sent.at(-1),'[]');
 console.log('Extension mock passed');
})().catch(err=>{console.error(err); process.exitCode=1;});
