// Test the deployed JS against a deterministic in-memory channel and image decoder.
const vm = require('node:vm')
const assert = require('node:assert/strict')
const src = require('node:fs').readFileSync(__dirname+'/../docs/teleop/RoBartLAN.html','utf8').split('<script>')[1].split('</script>')[0]
let clock=1000, poll
function page(native){
  const nodes={}, received=[]
  const button={setPointerCapture(){},dataset:{dir:'forward'}}
  const ctx={RTCPeerConnection:class{},performance:{now:()=>clock},
    setInterval:f=>{poll=f},document:{querySelectorAll:()=>[button],
    getElementById:id=>nodes[id]??={}}}
  if(native)ctx.webkit={messageHandlers:{robart:{postMessage:m=>received.push(m)}}}
  ctx.window=ctx
  vm.runInNewContext(src,ctx)
  return {nodes,received,button,ctx}
}
const phone=page(true), pilot=page(false)
const channel=()=>({label:'robart-1',readyState:'open',bufferedAmount:0,close(){this.readyState='closed'}})
const a=channel(),b=channel()
a.send=data=>b.onmessage({data})
b.send=data=>a.onmessage({data})
phone.ctx.attach(a)
pilot.ctx.attach(b)
a.onopen()
b.onopen()
function frame(id){
  const data='x'.repeat(36001)
  assert(phone.ctx.pushFrame(id,data))
  assert.equal(pilot.nodes.view.src,'data:image/jpeg;base64,'+data)
  pilot.nodes.view.onload()
}
frame('a')
pilot.button.onpointerdown({isPrimary:true,button:0})
frame('b')
pilot.button.onpointerup()
frame('c')
clock+=300
poll()
assert(pilot.button.disabled)
pilot.nodes.stop.onclick()
assert.deepEqual(phone.received,['ready','a|idle','b|forward','idle','c|idle','idle','idle','stop'])
a.bufferedAmount=80000
assert.equal(phone.ctx.pushFrame('late','x'),false)
console.log('PASS: chunks, acknowledgements, hold/release, stale image, stop, backpressure')
