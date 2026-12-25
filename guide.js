'use strict'
const tasks = Array.from(document.querySelectorAll('article input[type="checkbox"]'))
const key = 'robart-diy-v1'
const reset = document.querySelector('#reset')
const progressBar = document.querySelector('#progress')
const saved = document.querySelector('#saved')
try {
  const completed = JSON.parse(localStorage.getItem(key) || '[]')
  tasks.forEach(t => { t.checked = completed.includes(t.id) })
} catch {}
function update() {
  const done = tasks.filter(t => t.checked).map(t => t.id)
  progressBar.max = tasks.length
  progressBar.value = done.length
  document.querySelector('#score').textContent = done.length + ' / ' + tasks.length
  reset.hidden = !done.length
  try {
    localStorage.setItem(key, JSON.stringify(done))
    saved.textContent = 'Tiến độ lưu trên trình duyệt này.'
  } catch { saved.textContent = 'Tiến độ chỉ lưu trong lần mở này.' }
}
tasks.forEach(t => t.addEventListener('change', update))
reset.onclick = () => {
  if (!confirm('Xóa các dấu đã chọn trong sổ tay này?')) return
  tasks.forEach(t => { t.checked = false })
  update()
}
update()
document.querySelectorAll('pre').forEach(pre => {
  const button = document.createElement('button')
  button.textContent = 'Sao chép'
  button.onclick = async () => {
    const code = pre.querySelector('code')
    try {
      await navigator.clipboard.writeText(code.textContent)
      button.textContent = 'Đã sao chép'
    } catch {
      window.getSelection().selectAllChildren(code)
      button.textContent = 'Đã chọn · sao chép thủ công'
    }
    setTimeout(() => {button.textContent = 'Sao chép'},2500)
  }
  pre.append(button)
})
let closed = []
window.onbeforeprint = () => {
  closed = [...document.querySelectorAll('details:not([open])')]
  closed.forEach(d => {d.open=true})
}
window.onafterprint = () => closed.forEach(d => {d.open=false})
document.querySelector('#print').onclick = () => window.print()
const sections = [...document.querySelectorAll('article section')]
const links = document.querySelectorAll('aside a')
function highlight(){
  const active = sections.filter(s=>s.getBoundingClientRect().top<=145).pop() || sections[0]
  for(const a of links){
    if(a.hash==='#'+active.id) a.setAttribute('aria-current','location')
    else a.removeAttribute('aria-current')
  }
}
window.addEventListener('scroll',highlight,{passive:true})
highlight()
