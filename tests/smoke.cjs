// Run with Node.js. Exercises the HTML model with minimal DOM stand-ins.
const html = require('node:fs').readFileSync(require('node:path').join(__dirname,'..','Mnesa-Prototype.html'),'utf8')
const script = html.split('<script>')[1].split('</script>')[0]
const elements = {}
const documentStub = {getElementById: id => elements[id] ??= {}, addEventListener() {}}
const checks = new Function('document','setInterval','Date','localStorage',script + '\n' + `
let checks=0;function check(x){if(!x)throw Error('failed '+(checks+1));checks++}
let t=1000000000000;Date.now=()=>t; items=examples();render();
check(items.length===4&&$('heroTitle').textContent==='Drink water');
let before=items[0].next;toggle(1);check($('heroTitle').textContent==='Rest your eyes');
t+=2000;toggle(1);check(items[0].next===before+2000);
edit(1);for(let k of ['title','message','num','unit','durUnit'])$(k).value=draft[k];$('message').value='New';saveReminder();check(items[0].message==='New'&&items[0].next===before+2000);
edit();$('title').value='Test';$('num').value=2;$('unit').value='Seconds';draft.dur=4;$('durUnit').value='Seconds';$('dur').value=4;
testAlert();check(!$('toast').hidden);dismiss();saveReminder();
check(items.length===5);let id=items[4].id;t+=2000;tick();check(current.id===id);dismiss();
t+=2000;tick();check(status(items[4])==='Ended'&&current.id===id);dismiss();
toggle(id);check(upcoming(items[4]));removeReminder(id);check(items.length===4);
settings();showHistory();check(historyLog.length===3);
notify({alert:'Silent',style:0});check(!current&&historyLog.length===4);
return checks
`)(documentStub,()=>{},class extends Date {},{getItem(){return null},setItem(){}})
console.log(checks+' checks passed')
