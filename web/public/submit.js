// Live checks on the submit page. The form also works without this script.
const form = document.querySelector('[data-submit]')
const source = form.elements.source, report = form.querySelector('[data-report]'), send = form.querySelector('[data-send]')
const KEY = 'plugin-draft'
let timer, latest = 0

// Publish in the app opens this page with the source after the #, which never reaches the server by itself.
const packed = /^#source=([\w-]+)$/.exec(location.hash)?.[1]
if (packed) {
  history.replaceState(null, '', location.pathname + location.search)
  try { source.value = new TextDecoder().decode(Uint8Array.from(atob(packed.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0))) } catch { /* a broken link */ }
}
try { source.value ||= sessionStorage.getItem(KEY) ?? '' } catch { /* storage is off */ }

const keep = () => { try { sessionStorage.setItem(KEY, source.value) } catch { /* storage is off */ } }

async function check() {
  keep()
  if (!source.value.trim()) return
  const mine = ++latest
  report.firstElementChild?.classList.add('busy')
  try {
    const r = await fetch(form.dataset.lang === 'zh' ? '/zh/plugins/check' : '/plugins/check', { method: 'POST', body: source.value })
    const fragment = await r.text()
    if (mine !== latest) return
    report.innerHTML = fragment // rendered and escaped by our own server
    if (send) send.disabled = r.headers.get('X-Ready') !== 'yes'
  } catch { report.firstElementChild?.classList.remove('busy') }
}
const later = () => { keep(); clearTimeout(timer); timer = setTimeout(check, 450) }
async function load(file) {
  if (!file) return
  source.value = file.size > 200_000 ? '' : await file.text()
  check()
}

source.addEventListener('input', later)
form.querySelector('[data-file]').addEventListener('change', e => { load(e.target.files[0]); e.target.value = '' })
form.querySelector('[data-sample]').addEventListener('click', e => { source.value = e.target.dataset.sample; check(); source.focus() })
const editor = form.querySelector('.editor')
editor.addEventListener('dragover', e => { e.preventDefault(); editor.classList.add('drop') })
editor.addEventListener('dragleave', () => editor.classList.remove('drop'))
editor.addEventListener('drop', e => { e.preventDefault(); editor.classList.remove('drop'); load(e.dataTransfer.files[0]) })
form.addEventListener('submit', () => { try { sessionStorage.removeItem(KEY) } catch { /* storage is off */ } })
if (source.value) check()
