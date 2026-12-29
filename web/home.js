// The home page. Its demos are real: the bar, the carousel and the brush are driven by public/site.js.
import { readFileSync } from 'node:fs'
import { html, raw, icon } from './html.js'
import { layout, pluginRow } from './views.js'

const keys = (...k) => html`<span class="keys">${k.map(x => html`<kbd>${x}</kbd>`)}</span>`

/** What the app found in the demo pictures. Written by SiteMediaTests.swift, see tools/media/README.md. */
const demo = JSON.parse(readFileSync(new URL('demo.json', import.meta.url), 'utf8'))

const picture = (ctx, name, alt) => { const file = `${name}-${ctx.lang}`, [width, height] = demo.sizes[file]; return html`<img src="${ctx.asset(`media/${file}.webp`)}" width="${width}" height="${height}" alt="${alt}" loading="lazy">` }

// The app's panels, rebuilt with its own icons and measurements (CapsuleAndCardsViews.swift, TranslationPopoverView.swift). public/site.js brings them
// to life. To compare: SiteMediaTests.swift saves photos of the real ones as tools/media/out/ref-*.png.
const button = (name, label, act, text = '') => html`<button type="button" data-act="${act}" aria-label="${label}" title="${label}">${icon(name, 15, 2.2)}${text}</button>`
const small = (name, label, act) => html`<button type="button" class="tool" data-act="${act}" aria-label="${label}" title="${label}">${icon(name, 13, 1.85)}</button>`
const bar = ({ t }, plain = false, [name, label, act] = ['bookmark', t('Save', '收藏'), 'save']) => html`<div class="bar" role="toolbar" aria-label="${t('Action bar', '动作栏')}">
  ${button('copy', t('Copy', '复制'), 'copy')}${button('languages', t('Translate', '翻译'), 'translate')}${!plain && button('search', t('Search', '搜索'), 'search')}${plain ? button(name, label, act) : html`<span class="slot">${button(name, label, act, label)}</span>`}${button('sparkles', t('Explain', '解释'), 'ai', t('Explain', '解释'))}${button('more-horizontal', t('More actions', '更多动作'), 'more')}
</div>`
const ocrCard = ctx => html`<div class="glass ocr"><header>${small('image', ctx.t('Switch to a screenshot card', '转为图片卡'), 'image')}${small('x', ctx.t('Close', '关闭'), 'close')}</header><p data-text></p><footer>${bar(ctx)}</footer></div>`
const shotCard = (ctx, src = '') => html`<div class="glass shot"><header><button type="button" class="pill" data-act="redact"><span>${icon('eraser', 12, 1.85)}${ctx.t('Redact', '打码')}</span><span>${icon('shield-alert', 12, 1.85)}<b></b></span></button>${small('pin', ctx.t('Keep on desktop', '钉在桌面'), 'pin')}${small('x', ctx.t('Close', '关闭'), 'close')}</header>
  <div class="view"><canvas data-shot role="img" aria-label="${ctx.t('Screenshot', '截图')}"${src && raw(` data-src="${src}"`)}></canvas></div><footer data-actions>${bar(ctx, true)}</footer>
  <footer data-editor hidden><div class="tools">${[['mask', ctx.t('Mask', '遮盖')], ['mosaic', ctx.t('Mosaic', '马赛克')], ['box', ctx.t('Box', '红框')]].map(([tool, label], i) => html`<button type="button" data-tool="${tool}" aria-pressed="${i === 0}">${label}</button>`)}${small('undo-2', ctx.t('Undo', '撤销'), 'undo')}<button type="button" class="plain" data-act="cancel">${ctx.t('Cancel', '取消')}</button><button type="button" class="prime" data-act="apply">${ctx.t('Apply', '应用')}</button></div></footer></div>`
const chips = (from, to) => html`<span class="chip-text"><b data-from>${from}</b> <i>▾</i></span><i class="to">→</i><span class="chip-text"><b data-to>${to}</b> <i>▾</i></span>`
const translateCard = ({ t }, { from, to, source, text, other } = {}) => html`<div class="glass translate"><header>${chips(from, to)}<span class="chip-text engine">${t('Google Translate', 'Google 翻译')} <i>▾</i></span>${small('pin', t('Keep open', '固定'), 'pin')}${small('x', t('Close', '关闭'), 'close')}</header>
  <p class="source">${icon('chevron-right', 11, 1.85)}<b>${t('Original', '原文')}</b><span data-source>${source}</span></p><p data-text aria-live="polite">${text}</p>
  <button type="button" class="source" data-act="other">${icon(other ? 'chevron-down' : 'chevron-right', 11, 1.85)}<b>${t('Apple Translation', 'Apple 翻译')}</b></button>${other && html`<p class="other">${other}</p>`}
  <footer>${small('volume', t('Read aloud', '朗读'), 'speak')}<button type="button" class="word" data-act="back">${t('Back', '回译')}</button>${small('text-search', t('Explain in context', '语境解释'), 'explain')}<button type="button" class="plain" data-act="copy">${icon('copy', 13, 1.85)}${t('Copy', '复制')}</button></footer></div>`
const templates = ctx => html`<template id="bar">${bar(ctx)}</template><template id="ocr">${ocrCard(ctx)}</template><template id="shot">${shotCard(ctx)}</template><template id="translate">${translateCard(ctx)}</template><template id="icons">${['external-link', 'mail', 'clock', 'calculator', 'code', 'lock', 'calendar', 'plane', 'ruler'].map(name => html`<i data-icon="${name}">${icon(name, 15, 2.2)}</i>`)}</template>`
const cursor = raw('<svg class="cursor" viewBox="0 0 24 24" width="24" height="24" aria-hidden="true"><path d="M5 2v17.2l4.3-4 2.6 6.1 3-1.3-2.6-6h5.9z"/></svg>')
const replay = ({ t }) => html`<button type="button" class="replay" data-replay>${icon('rotate-ccw', 15)}${t('Replay', '重播演示')}</button>`
const lights = raw('<span class="lights" aria-hidden="true"><i></i><i></i><i></i></span>')

/** A message on the desk; site.js selects its sentence, and visitors can too. */
const selecting = ctx => {
  const { t } = ctx
  return html`<div class="desk opening" data-select>
  <article class="window mail">${lights}
    <h2>${t('Friday in Kyoto', '发布时间调整')}</h2><p class="from">${t('Haruka Mori', 'Sarah Kim')}</p>
    <p>${t('ミアさん、', 'Hi all,')}</p>
    <p data-line data-from="${t('Japanese', 'English')}" data-to="${t('English', '简体中文')}" data-translation="${t('Rain is forecast tomorrow, so we’ll meet at the north exit of the station instead.', '发布时间调整至周四，以便团队完成安全审查。')}">${t('明日は雨の予報なので、集合場所を駅の北口に変更します。', 'We’re moving the launch to Thursday so the team can finish the security review.')}</p>
    <p>${t('夕食の予算は一人 3 * 248 + 56 円です。', 'Launch dinner is 3 * 248 + 56 in total.')}</p>
  </article>
  ${cursor}${replay(ctx)}
</div>`
}

/** The bar with its ••• menu open. One line is chosen. */
const more = (ctx, chosen, plugin) => {
  const { t } = ctx
  const lines = [['type', t('Transform Text…', '文本转换…')], ['share', t('Share', '分享')], ['quote', t('Copy as Quote', '复制为引用')], ['volume', t('Speak', '朗读')], ...plugin ? [plugin] : []]
  return html`<div class="visit" inert>${bar(ctx)}<p class="glass list">${lines.map(([name, label]) => { const line = html`${icon(name, 14, 1.85)}${label}`; return name === chosen ? html`<b>${line}</b>` : html`<span>${line}</span>` })}</p></div>`
}

const strip = status => html`<p class="glass strip visit">${icon('x', 11, 1.85)}<i class="spin"></i>${status}</p>`
const field = (before, after, status) => html`<div class="field"><p><span class="was"><mark>${before}</mark></span><span class="late">${after}</span></p>${strip(status)}</div>`
/**
 * The actions people use most, one tab each. A film plays when its tab is chosen, and without motion it shows its last frame.
 * `mark` is the selected text, `.visit` comes and goes, `.late` comes last (see "Films" in site.css).
 */
const everyday = ctx => {
  const { t } = ctx, clips = t('PopAllInOne Clips · 2026-12-26', 'PopAllInOne 摘录 · 2026-12-26') // the note in the photo
  const craft = t('A good tool disappears in your hand.', '好的工具会消失在手里，眼前只剩正在做的事。'), essay = t('A small workshop', '小作坊手记')
  const hit = (host, title, text) => html`<li><small>${icon('globe', 11, 1.85)}${host}</small><b>${title}</b><span>${text}</span></li>`
  return [
    ['read', 'languages', t('Translate', '翻译'), t('Compare translations across multiple engines side by side, with editable source text.', '支持多引擎译文纵向对照，可直接修改原文或手动输入翻译。'), html`
      <article class="window doc">${lights}<p class="from">${t('Ciencia · Revista Marea', 'Science · The Tidal Review')}</p><h3>${t('El animal que piensa con los brazos', 'The animal that thinks with its arms')}</h3>
        <p><mark>${t('Un pulpo tiene unos 500 millones de neuronas, y la mayoría están en sus brazos.', 'An octopus has about 500 million neurons, and most of them are in its arms.')}</mark> ${t('Cada brazo puede explorar por su cuenta.', 'Each arm can explore on its own.')}</p></article>
      <div class="visit">${bar(ctx)}</div>
      ${translateCard(ctx, {
        from: t('Español', 'English'), to: t('English', '简体中文'), source: t('Un pulpo tiene unos 500 millones de neuronas, y la mayoría…', 'An octopus has about 500 million neurons, and most of them…'),
        text: t('An octopus has about 500 million neurons, and most of them are in its arms.', '章鱼约有 5 亿个神经元，其中大部分位于腕足中。'), other: t('An octopus has some 500 million neurons, most of them in the arms.', '一只章鱼大约有 5 亿个神经元，大多数都在它的腕上。') })}`],
    ['ask', 'sparkles', t('Ask AI', 'AI 提问'), t('Send selected text with a custom prompt to Claude, ChatGPT or local models with streaming output.', '结合当前选中文本向 Claude、ChatGPT 或本机模型提问，支持流式输出与多轮追问。'), html`
      <article class="window doc">${lights}<p class="from">${t('Lease agreement.pdf', '租房合同.pdf')}</p><h3>${t('6. Ending the lease', '六、提前解约')}</h3>
        <p><mark>${t('Either party may end this lease early with 60 days’ written notice to the other.', '任何一方提前解除本合同，须提前 60 日书面通知对方。')}</mark> ${t('The deposit is returned within 14 days of the final inspection.', '押金于验房后 14 日内退还。')}</p></article>
      <div class="glass question visit"><p>${t('I want to move out on March 1. When do I have to tell them?', '计划 3 月 1 日搬离，最晚须在哪天通知？')}</p><footer><b>${icon('sparkles', 12, 1.85)}Claude</b><span>${t('80 characters', '21 字')}</span>${icon('circle-arrow-up', 22, 1.6)}</footer></div>
      <div class="glass answer"><header>${icon('sparkles', 14, 1.85)}<b>Claude</b>${small('pin', t('Keep open', '固定'), 'pin')}${small('x', t('Close', '关闭'), 'close')}</header><p class="mine">${t('I want to move out on March 1. When do I have to tell them?', '计划 3 月 1 日搬离，最晚须在哪天通知？')}</p>
        <p data-text><b>${t('By December 31.', '最晚 12 月 31 日。')}</b><br>${t('That is 60 days before March 1. Written notice is required, so a phone call is not sufficient.', '从 3 月 1 日倒推 60 天为 12 月 31 日。条款要求书面通知，仅口头或电话通知无效。')}</p></div>`],
    ['save', 'bookmark', t('Save', '收藏'), t('Adds the selection to today’s clips in Apple Notes, Obsidian, Notion and more, with the page title, link and time.', '一键追加到当天的摘录，附带网页标题、链接与时间，可存入 Apple 备忘录、Obsidian、Notion 等笔记应用。'), html`
      <article class="window doc">${lights}<p class="from">${t('Essay · The Bench', '随笔 · 工作台')}</p><h3>${essay}</h3><p><mark>${craft}</mark></p></article>
      <div class="visit">${bar(ctx)}</div>
      <div class="result">${picture(ctx, 'notes', t('Two clips in Apple Notes, each with the page title, a link and the time', '「备忘录」中的两条摘录，各附网页标题、链接和时间'))}</div>
      <p class="glass said late">${icon('circle-check', 14, 1.85)}${t(`Appended to Apple Notes “${clips}”`, `已追加到 Apple 备忘录「${clips}」`)}</p>`],
    ['find', 'search', t('Search', '搜索'), t('Opens Google, Perplexity or any other engine in your browser. With a search API connected, results show up right there.', '在当前浏览器中打开 Google、Perplexity、小红书等引擎；接入搜索接口后，结果直接显示在原处。'), html`
      <article class="window doc">${lights}<p class="from">${t('Trail cooking', '山野炊事')}</p><h3>${t('Pasta at the high camp', '在高山营地煮面')}</h3><p>${t('Leave it in longer: the ', '面条要多煮几分钟，因为')}<mark>${t('boiling point of water at 10,000 feet', '海拔 3000 米处水的沸点')}</mark>${t(' is lower than at home.', '比平地低。')}</p></article>
      <div class="visit">${bar(ctx)}</div>
      <div class="glass hits"><header>${icon('search', 15, 1.85)}<b>${t('boiling point of water at 10,000 feet', '海拔 3000 米处水的沸点')}</b><span>Tavily <i>▾</i></span>${small('copy', t('Copy all', '复制全部'), 'copy')}${small('pin', t('Keep open', '固定'), 'pin')}${small('x', t('Close', '关闭'), 'close')}</header>
        <p>${t('Water boils at about 194 °F (90 °C) at 10,000 feet, instead of 212 °F at sea level.', '海拔 3000 米处，水约在 90 °C 沸腾，比海平面低约 10 °C。')}</p>
        <ul>${hit('altitude.example', t('Boiling point by altitude', '不同海拔的水沸点对照表'), t('It drops by about 1 °F for every 500 feet you climb.', '海拔每升高约 300 米，沸点下降约 1 °C。'))}${hit('campkitchen.example', t('Why food cooks slowly in the mountains', '为什么高山上煮东西更慢'), t('The water boils sooner, but it is not as hot.', '水更早沸腾，但温度没有那么高。'))}</ul></div>`],
    ['speak', 'volume', t('Speak', '朗读'), t('Step back or ahead by a sentence, drag to any place, and pick the speed and the voice. Press play to try it.', '可按句后退或前进、拖动进度、调整语速、更换音色，读完还能再听一遍。点击播放即可试听。'), html`
      <article class="window doc" lang="en">${lights}<p class="from">William Wordsworth, 1807</p><h3>I Wandered Lonely as a Cloud</h3><p data-poem><mark>I wandered lonely as a cloud<br>That floats on high o’er vales and hills,<br>When all at once I saw a crowd,<br>A host, of golden daffodils;</mark></p></article>
      ${more(ctx, 'volume')}
      <div class="glass speech" role="group" aria-label="${t('Read aloud', '朗读')}" data-speech data-now="off">
        <button type="button" aria-label="${t('Previous sentence', '上一句')}">${icon('skip-back', 14, 2)}</button><button type="button" aria-label="${t('Play', '播放')}">${icon('play', 14, 2)}${icon('pause', 14, 2)}${icon('rotate-ccw', 14, 2)}</button><button type="button" aria-label="${t('Next sentence', '下一句')}">${icon('skip-forward', 14, 2)}</button>
        <input type="range" max="100" step="any" value="0" aria-label="${t('Position', '朗读进度')}">
        <label><span>1×</span><select aria-label="${t('Reading speed', '朗读速度')}">${[0.75, 1, 1.25, 1.5, 2].map(x => html`<option value="${x}"${x === 1 && raw(' selected')}>${x}×</option>`)}</select></label><label>${icon('speech', 15, 1.85)}<select aria-label="${t('Voice', '音色')}"></select></label>
        <button type="button" aria-label="${t('Stop', '停止朗读')}">${icon('x', 12, 1.85)}</button></div>
      <p class="glass said" role="status" data-mute hidden>${t('This browser has no voice to read with. Try another one.', '此浏览器没有可用的朗读语音，请换个浏览器试听。')}</p>`],
    ['define', 'book-open', t('Look Up', '词典'), t('Click Look Up on a word to open the macOS dictionary popup right there. Longer text opens in the Dictionary app.', '选中单词后点击「查询」，即在原处打开 macOS 自带的词典弹窗；较长的内容会在「词典」App 中打开。'), html`
      <article class="window page" lang="en">${lights}<p class="line"><span>Soft&nbsp;</span><mark>alpenglow</mark><span>&nbsp;first,</span></p><p>then a thousand stars.</p></article>
      <div class="visit">${bar(ctx, false, ['book-open', t('Look Up', '查询'), 'lookup'])}</div>
      <img class="lookup" src="${ctx.asset('media/lookup.webp')}" width="${demo.sizes.lookup[0]}" height="${demo.sizes.lookup[1]}" loading="lazy" alt="${t('The macOS dictionary popup, pointing at the word alpenglow', 'macOS 自带的词典弹窗，指向单词 alpenglow')}">`]
  ]
}

/** What is typed changes where it stands: two films side by side. */
const writing = ctx => {
  const { t } = ctx
  return [
    ['fix', t('Proofread and polish', '校对与润色'), t('Fix mistakes, or make the text clearer or shorter. The result goes straight back into the field, and ⌘Z undoes it.', '修正错字，或让表达更通顺、更精简，结果直接写回，⌘Z 可撤销。'), html`
      <article class="window compose">${lights}<p class="from">${t('To: Claire Dubois', '收件人：陈思远')}</p><p class="from">${t('Subject: Files for Friday', '主题：周五交付文件')}</p>
        ${field(t('Thanks for you’re patience, we recieved the files yesterday and will send them back untill Friday.', '谢谢你的耐心等侯，文件昨天以经收到了，我们周五前在发还给你。'),
          html`${t('Thanks for ', '谢谢你的耐心等')}<em>${t('your', '候')}</em>${t(' patience, we ', '，文件昨天')}<em>${t('received', '已')}</em>${t(' the files yesterday and will send them back ', '经收到了，我们周五前')}<em>${t('by', '再')}</em>${t(' Friday.', '发还给你。')}`, t('Proofread', '校对'))}</article>
      <p class="caps late">${keys('⌘', 'Z')} ${t('to restore the original text', '随时撤销并恢复原文')}</p>`],
    ['send', t('Translate and replace', '翻译并替换'), t('Select what you typed and press a shortcut to swap it for the translation, without opening a window.', '选中输入框中的文字，按下快捷键即可替换为译文，无需打开弹窗。'), html`
      <article class="window compose chat">${lights}<p class="from">Claire Dubois</p>
        <p class="theirs">${t('Bonjour ! Le contrat est-il prêt ?', 'Hi! Is the contract ready?')}</p>
        ${field(t('Almost. You will have it by noon on Thursday.', '已接近完成，周四中午前发送给你。'), t('Presque. Vous l’aurez jeudi avant midi.', 'Almost done. I will send it to you before noon on Thursday.'), t('Translating into Français…', '正在翻译为 English…'))}</article>`]
  ]
}

/** Single-line examples for the offline content recognition carousel. */
const recognitionSlides = ctx => {
  const { t } = ctx
  return [
    {
      label: t('Math', '算式'),
      line: html`${t('Total cost:', '费用合计')} <button type="button">3 * 248 + 56</button>`
    },
    {
      label: t('Color', '颜色'),
      line: html`${t('Primary button color:', '主按钮色值')} <button type="button">#1F6FF5</button>`
    },
    {
      label: t('Units', '单位'),
      line: html`${t('Checked luggage limit:', '托运行李限重')} <button type="button">${t('23 kg', '50 lb')}</button>`
    },
    {
      label: t('Timestamp', '时间戳'),
      line: html`${t('Incident timestamp:', '异常发生时间')} <button type="button">1766412000</button>`
    },
    {
      label: 'Cron',
      line: html`${t('Backup schedule:', '定时备份计划')} <button type="button">30 2 * * 1-5</button>`
    },
    {
      label: 'JSON',
      line: html`${t('Service config:', '服务配置')} <button type="button">{"plan":"pro","seats":4}</button>`
    },
    {
      label: 'Base64',
      line: html`${t('Encoded payload:', 'Base64 内容')} <button type="button">cGxlYXNlIGJyaW5nIGNha2U=</button>`
    },
    {
      label: t('Flight', '航班'),
      line: html`${t('Scheduled arrival:', '预计抵达航班')} <button type="button" data-icon="plane" data-label="${t('Flight UA 857', '航班 MU5137')}" data-says="${t('Opens live flight status in the app.', '在应用中直接打开该航班动态。')}">${t('UA 857', 'MU5137')}</button>`
    }
  ]
}

/** Additional capabilities, each shown with an enlarged UI detail. */
const extras = ctx => {
  const { t } = ctx, menu = lines => html`<div class="table">${lines.map(([a, b]) => html`<span>${a}</span><span>${b}</span>`)}</div>`
  const drinks = t([['抹茶ラテ', 'Matcha latte', '520'], ['ほうじ茶', 'Roasted tea', '380'], ['柚子ソーダ', 'Yuzu soda', '450']], [['抹茶ラテ', '抹茶拿铁', '520'], ['ほうじ茶', '焙茶', '380'], ['柚子ソーダ', '柚子苏打', '450']])
  return [
    ['board', html`${menu(drinks.map(d => [d[0], d[2]]))}${icon('arrow-right', 22)}${menu(drinks.map(d => [d[1], d[2]]))}`, t('In-place image translation', '图片原位翻译'), t('Recognizes text in a screenshot and renders the translation back in place as a new image.', '识别截图中的文字并将译文回填至原位置，生成译后图片。')],
    ['sheet', html`<table><tr><th></th><th>A</th><th>B</th><th>C</th></tr>${t([['Trail', 'Miles', 'Climb'], ['Bumpass Hell', '2.6', '300 ft'], ['Lassen Peak', '5.1', '2,000 ft']], [['步道', '里程', '爬升'], ['邦帕斯地热谷', '4.2 km', '90 m'], ['拉森峰', '8.2 km', '610 m']]).map((r, i) => html`<tr><th>${i + 1}</th>${r.map(c => html`<td>${c}</td>`)}</tr>`)}</table>`, t('Screenshot table extraction', '截图表格提取'), t('Extracts tables from screenshots and pastes into spreadsheets with rows and columns intact. Requires macOS 26 or later.', '从截图中提取表格结构，粘贴至电子表格时保持原有行列。需 macOS 26 及以上。')],
    ['note-file', html`<pre><b># ${t('Reading a trail map', '步道地图阅读指南')}</b>

${t('Contour lines join points of\nequal height.', '等高线连接海拔相同的\n各个点位。')}

| ${t('Color', '颜色')} | ${t('Meaning', '含义')} |
| --- | --- |
| ${t('Brown', '棕色')} | ${t('Contours', '等高线')} |</pre>`, t('Web article clipping', '网页正文归档'), t('Select a link and click Save to archive the article, including formulas, code and tables, as Markdown.', '选中网址点击「收藏」，自动提取正文、公式、代码与表格并保存为 Markdown 笔记。')],
    ['quiet-site', html`<p class="glass list"><span>${icon('circle-pause', 14)}${t('Pause Auto-Popup for 15 Minutes', '暂停自动弹出 15 分钟')}</span><b>${icon('globe', 14)}${t('Disable Auto-Popup on figma.com', '在 figma.com 停用自动弹出')}</b></p>`, t('Per-app and per-site rules', '按应用与网站精准控制'), t('Disable auto-popup for one app or website, or pause it everywhere for 15 minutes.', '支持按单个应用或网站停用自动弹出，也可将全部应用暂停 15 分钟。')]
  ]
}

/** Supported service providers as an interactive sentence. */
const services = ({ t }) => {
  const pick = (label, options) => html`<select aria-label="${label}">${options.map(o => html`<option>${o}</option>`)}</select>`
  const http = t('custom HTTP endpoints', '自定义 HTTP 接口')
  const translate = pick(t('Translate with', '翻译服务'), [t('Google Translate', 'Google 翻译'), t('Apple Translation', 'Apple 翻译'), 'DeepL', t('custom AI', '自定义 AI'), t('local Hy-MT3', '本机 Hy-MT3'), http])
  const ask = pick(t('AI provider', 'AI 服务'), ['Claude', 'ChatGPT', 'Claude Code', 'Codex', 'Gemini', 'Anthropic API', t('OpenAI-compatible APIs', 'OpenAI 兼容接口'), t('local Ollama', '本机 Ollama')])
  const search = pick(t('Search engine', '搜索引擎'), ['Google', t('any search URL', '任意搜索网址'), 'Brave', 'Tavily', 'Exa', 'Serper', 'Firecrawl', 'SearXNG'])
  const read = pick(t('OCR engine', '文字识别'), ['Apple Vision', t('vision models', '视觉大模型'), t('Baidu OCR', '百度 OCR'), 'Tesseract', 'PaddleOCR'])
  const speak = pick(t('Speech engine', '语音合成'), [t('macOS voices', 'macOS 语音'), t('local Kokoro', '本机 Kokoro'), t('OpenAI-compatible speech APIs', 'OpenAI 兼容语音接口')])
  const save = pick(t('Notes target', '笔记目标'), [t('Apple Notes', 'Apple 备忘录'), 'Obsidian', 'Notion', 'Logseq', 'Bear', t('Markdown files', 'Markdown 文件')])
  return t(html`<span><span>Translate with ${translate},</span> <span>query ${ask},</span></span> <span><span>search via ${search}.</span> <span>Extract text with ${read},</span></span> <span><span>listen via ${speak}</span> <span>and save notes to ${save}.</span></span>`,
    html`<span><span>翻译使用 ${translate}，</span><span>提问接入 ${ask}，</span></span><span><span>搜索使用 ${search}。</span><span>屏幕识别采用 ${read}，</span></span><span><span>朗读使用 ${speak}，</span><span>笔记保存至 ${save}。</span></span>`)
}

/** The primary download action. */
const get = ctx => {
  const { t, release, repo, path } = ctx
  return html`<div class="get">
    <a class="button large" href="${release?.url ?? `https://github.com/${repo}`}">${icon(release ? 'download' : 'code', 18)}${release ? t('Download for Mac', '下载 Mac 版') : t('View source', '获取源代码')}</a>
    <p class="note">${release ? html`${release.version} · ${(release.bytes / 1e6).toFixed(0)} MB · ` : html`${t('Signed release package coming soon.', '签名安装包即将发布。')}<br>`}${t('macOS 14 or later', 'macOS 14 及以上')}<br>${ctx.pathname !== '/download' && html`<a href="${path('/download')}">${t('Installation guide', '查看安装说明')}</a> · `}<a href="${ctx.pathname === '/download' ? '' : path('/')}#windows">${t('Windows preview', 'Windows 预览版')}</a></p>
  </div>`
}

export function home(ctx, plugins) {
  const { t, path } = ctx, films = everyday(ctx), slides = recognitionSlides(ctx), muse = plugins.find(p => p.id === 'send-to-muse')
  const faq = [
    [t('Is there a Windows version?', '有 Windows 版吗？'), html`${t('Yes, as a preview for x64 and ARM64. It is still being tested, and there is no public download yet.', '有，目前为预览版，支持 x64 和 ARM64。该版本仍在测试，暂未提供公开下载。')} <a href="#windows">${t('See the Windows preview', '查看 Windows 预览版')}</a>`],
    [t('Is PopAllInOne free and open source?', '是否免费开源？'), t('Yes. PopAllInOne is free and open source under GPL-3.0 with no paid tier. Third-party online services you connect, such as DeepL or commercial AI APIs, are billed directly by those providers.', '是。PopAllInOne 采用 GPL-3.0 协议完全免费开源，无付费版本。用户自行接入的第三方在线服务（如 DeepL 或商业 AI 接口）由对应服务商计费。')],
    [t('Why are Accessibility and Screen Recording permissions required?', '为什么需要「辅助功能」和「屏幕录制」权限？'), t('Accessibility enables reading selected text and performing safe in-place replacement. Screen Recording is used solely for Screen Brush OCR and screenshots. Text selection works with Accessibility alone.', '「辅助功能」用于读取所选文本及执行安全的原位替换；「屏幕录制」仅用于屏幕画笔识别与截图。仅授予前者即可使用划词功能。')],
    [t('Why does macOS 27.3 display a detailed permission warning?', '为什么 macOS 27.3 会显示权限安全提示？'), t('macOS 27.3 renamed this permission to System & App Protection Override and lists all theoretical capabilities granted by the entitlement. PopAllInOne uses it strictly to read selected text and perform in-place replacement; it does not log keystrokes, and its source code is publicly auditable. Permissions granted prior to 27.3 remain valid.', 'macOS 27.3 将该权限更名为「系统与App保护覆盖」，并按系统规范列出该权限的全部理论能力。PopAllInOne 仅将其用于读取所选文本与原位替换，不记录键盘输入，且全部源代码公开可查。在 27.3 之前授予的权限保持有效。')],
    [t('Can it be used offline without AI?', '是否支持无 AI 离线使用？'), t('Yes. Copying, text transformations, offline content recognition, Vision OCR, screenshots and privacy redaction all run locally without network access. macOS 26 or later also includes offline Apple Translation.', '支持。复制、文本转换、内容识别、屏幕文字提取、截图与隐私脱敏均在本地离线运行。macOS 26 及以上系统同时支持离线 Apple 翻译。')],
    [t('How do I disable auto-popup for specific apps or websites?', '如何在特定应用或网站中停用自动弹出？'), t('Open the ••• menu on the action bar to disable auto-popup for the active app or website. You can also configure the bar to appear only on the ⌥⌘P shortcut.', '点击动作栏的 ••• 菜单，即可针对当前应用或当前网站停用自动弹出，也可在设置中改为仅通过快捷键 ⌥⌘P 呼出。')],
    [t('How do updates work?', '如何获取版本更新？'), t('With automatic updates enabled, the app checks for new releases and updates in place, or you can check manually in Settings › About. Settings, history and system permissions are preserved.', '开启自动更新后，应用会自动检测并完成更新；也可在「设置 › 关于」中手动检查。更新过程会保留现有设置、历史记录与系统权限。')]
  ]
  return layout(ctx, {
    title: t('PopAllInOne: All-in-one macOS selection utility for the AI era', 'PopAllInOne：AI 时代的 macOS 全能划词弹窗工具'), page: 'home',
    description: t('A free, open-source macOS selection and screen-capture utility. Copy, translate, search, query AI, save notes and run plugins right at the pointer.', '免费开源的原生 macOS 划词与屏幕采集工具。划选文字或使用屏幕画笔，即可在指针旁完成复制、翻译、搜索、AI 提问、笔记归档与插件扩展。'),
    body: html`
<section class="hero sky" data-select>
  <h1>${t(
    html`<span class="picked" data-line data-from="English" data-to="Español" data-translation="Utilidad de selección todo en uno">All-in-one selection utility</span> <span class="then">for the AI era.</span>`,
    html`<span class="then">AI 时代的</span><span class="picked" data-line data-from="简体中文" data-to="English" data-translation="All-in-one selection popup utility">全能划词弹窗工具</span>`
  )}</h1>
  <p class="lead">${t('A native macOS selection and screen-capture utility. Copy, translate, search, query AI, save notes or run plugins right at the pointer in any app. ', '原生 macOS 划词与屏幕采集工具。在任意应用内划选文本或使用屏幕画笔，即可在指针旁完成复制、翻译、搜索、AI 提问、笔记保存与插件扩展。')}<span class="try">${t('Select any text on this page to try it.', '可直接划选本页文字体验。')}</span></p>
  ${get(ctx)}
  ${cursor}${replay(ctx)}
</section>

<section class="scenes">
  <div class="scenes-head">
    <h2>${t('Everyday actions', '常用功能')}</h2>
    <fieldset aria-label="${t('Everyday actions', '常用功能')}">
      ${films.map(([id, name, title], i) => html`<label class="tab"><input type="radio" name="scene" value="${id}"${i === 0 && raw(' checked')}><span>${icon(name, 17)}${title}</span></label>`)}
    </fieldset>
  </div>
  ${films.map(([id, , , text]) => html`<p class="desc" data-scene="${id}">${text}</p>`)}
  <div class="desk" data-film>${films.map(([id, , , , film]) => html`<div class="scene" data-scene="${id}"${id !== 'speak' && raw(' inert')}>${film}</div>`)}</div>
  <dl>
    <div><dt>${t('More for text', '更多文字操作')}</dt>${[['copy', t('Copy', '复制')], ['scissors', t('Cut', '剪切')], ['clipboard-paste', t('Paste', '粘贴')], ['file-text', t('Copy Plain Text', '复制纯文本')], ['quote', t('Copy as Quote', '复制为引用')], ['type', t('Transform Text', '文本转换')], ['share', t('Share', '分享')]].map(([name, label]) => html`<dd>${icon(name, 17)}${label}</dd>`)}</div>
    <div><dt>${t('For screenshots', '截图操作')}</dt>${[['image', t('Copy Image', '复制图片')], ['scan-text', t('Extract Text', '提取文字')], ['languages', t('Translate Image', '翻译图片')], ['pin', t('Pin to Screen', '贴在屏幕上')], ['download', t('Save Image', '保存图片')]].map(([name, label]) => html`<dd>${icon(name, 17)}${label}</dd>`)}</div>
  </dl>
</section>

<section class="writing">
  <h2>${t('Rewrite and translate in place', '原位改写与翻译')}</h2>
  <div class="cards">${writing(ctx).map(([id, title, text, film], i) => html`<figure><div class="desk" data-film="${i * 2200}"><div class="scene" data-scene="${id}" inert>${film}</div></div><figcaption><b>${title}</b> ${text}</figcaption></figure>`)}</div>
</section>

<section class="note-demo">
  <div class="section-head">
    <h2>${t('Offline content recognition', '离线内容识别')}</h2>
    <p>${t('Automatically detects math, colors, timestamps, JSON, Base64, cron expressions, code and links offline on your Mac. macOS 26+ also recognizes dates, addresses, flights, tracking numbers and unit conversions.', '本机离线识别算式、颜色、时间戳、JSON、Base64、Cron 表达式、代码与链接，结果直接显示在动作栏。macOS 26 及以上同时支持日期、地址、航班、快递单号与单位换算。')}</p>
  </div>
  <div class="desk carousel-stage" data-note-carousel>
    <div class="carousel-track">
      ${slides.map((s, i) => html`<div class="carousel-slide${i === 0 ? ' active' : ''}" data-slide="${i}"${i === 0 ? '' : raw(' hidden')}><p class="carousel-line">${s.line}</p></div>`)}
    </div>
    <div class="carousel-dots" role="tablist" aria-label="${t('Recognition examples', '识别示例')}">
      ${slides.map((s, i) => html`<button type="button" role="tab" aria-selected="${i === 0}" data-slide-to="${i}">${s.label}</button>`)}
    </div>
    ${cursor}
  </div>
</section>

<section class="split avoid">
  <div>
    <h2>${t('Stays clear of built-in popups', raw('自动避让<wbr>应用自带弹窗'))}</h2>
    <p>${t('ChatGPT and other apps show a button of their own when you select text. The action bar looks around the selection first and opens on the free side, so both stay visible and clickable.', 'ChatGPT 等应用在选中文字后，会弹出自己的按钮。动作栏会先看清选区四周，再从空着的一侧打开，两个弹窗互不遮挡，均可直接点击。')}</p>
    <p class="note">${t('If a popup is not recognized, drag the bar by ••• to a better place. It is remembered for that app or website.', '遇到无法识别的弹窗时，按住 ••• 将动作栏拖到合适的位置，同一应用或网站会沿用该位置。')}</p>
  </div>
  <div class="desk" data-avoid>
    <article class="window gpt">${lights}<p class="from">ChatGPT</p>
      <div class="log"><p class="mine"><span data-line data-from="${t('English', '简体中文')}" data-to="${t('Español', 'English')}" data-translation="${t('En un pasillo estrecho, alguien viene directo hacia mí. ¿Cómo no chocamos?', 'Someone is walking straight at me in a narrow hallway. How do we not bump into each other?')}">${t('Someone is walking straight at me in a narrow hallway. How do we not bump into each other?', '窄路上迎面来人，怎么走才不会撞上？')}</span></p>
        <p><span data-line data-from="${t('English', '简体中文')}" data-to="${t('Español', 'English')}" data-translation="${t('Mira hacia qué lado va y toma el otro. Si los dos vais hacia el mismo, párate un momento y déjale pasar.', 'See which side they take, then take the other one. If you both step the same way, stop for a moment and let them go first.')}">${t('See which side they take, then take the other one. If you both step the same way, stop for a moment and let them go first.', '先看对方往哪边走，再走另一边。如果两个人同时让向同一边，就停一下，让对方先走。')}</span></p></div>
      <div class="composer"><p data-quote hidden></p><p>${icon('plus', 18)}<span>${t('Ask anything', '询问任何问题')}</span>${icon('arrow-up', 18, 2)}</p></div></article>
    ${cursor}${replay(ctx)}
  </div>
</section>

<section class="brush">
  <div class="section-head">
    <h2>${t(raw('Screen Brush:<br><span class="brushed">highlight or circle.</span>'), raw('屏幕画笔：<wbr><span class="brushed">涂抹取字，画圈截图</span>'))}</h2>
    <p>${t('Highlight text to extract it offline from videos, images or locked PDFs, or circle any area to capture a screenshot card. A single brush detects both gestures automatically.', '涂抹文字即可从视频、图片或受限 PDF 中离线识别提取；画圈即可将任意区域保存为截图卡片。单支画笔自动区分两种手势。')}</p>
  </div>
  <div class="desk" data-brush data-words="${JSON.stringify(demo.poster)}">
    <figure class="window poster">${lights}<img src="${ctx.asset('media/poster.webp')}" width="2000" height="1482" alt="${t('A 1938 national park poster: a volcano with a long plume of smoke, and a list of activities', '一张 1938 年的国家公园海报：冒着长烟的火山，旁边是活动列表')}" draggable="false"></figure>
    <canvas class="ink" aria-hidden="true"></canvas>
    <p class="hint">${t('Interactive demo: highlight a line of text, or circle an area', '交互演示：涂抹一行文字，或画圈截取区域')}</p>
    <div class="landing" aria-live="polite"></div>
    <p class="caps">${keys('⌥', 'S')}</p>
  </div>
  <p class="under"><button type="button" class="link" data-play="text">${t('Demo: highlight text', '演示：涂抹取字')}</button><button type="button" class="link" data-play="shot">${t('Demo: circle capture', '演示：画圈截图')}</button><span class="note">${t('Poster: Lassen Volcanic National Park, WPA, 1938. Library of Congress, public domain.', '海报：拉森火山国家公园，WPA，1938 年。美国国会图书馆藏，公有领域。')}</span></p>
</section>

<section class="split redact">
  <div>
    <h2>${t(raw('Automatic <span class="covered">privacy redaction</span>'), raw('截图自动<wbr><span class="covered">隐私脱敏</span>'))}</h2>
    <p>${t('Automatically detects phone numbers, emails, card numbers and other sensitive items offline. Click “3 Found · Redact” to review or add masks, then apply. Export is blocked if redaction fails for any reason.', '离线自动检测截图中的电话、邮箱、银行卡号等敏感信息。点击「检出 3 处 · 一键打码」确认或补充遮盖区域并应用；若脱敏渲染异常，导出将被自动阻止。')}</p>
    <p class="note">${t('The annotation editor also supports arrows, rectangles, text and step numbers.', '独立编辑窗口同时支持箭头、方框、文字与步骤序号标注。')}</p>
  </div>
  <div class="desk" data-redact data-boxes="${JSON.stringify(demo.receipt[ctx.lang])}">${shotCard(ctx, ctx.asset(`media/receipt-${ctx.lang}.webp`))}</div>
</section>

<section class="extras">
  <h2>${t('More built-in capabilities', '更多内置能力')}</h2>
  <div>${extras(ctx).map(([kind, piece, title, text]) => html`<figure class="${kind}"><div aria-hidden="true">${piece}</div><figcaption><b>${title}</b> ${text}</figcaption></figure>`)}</div>
</section>

<section class="gallery">
  <h2>${t('History & customization', '历史记录与自定义')}</h2>
  <div class="wall">
    <figure>${picture(ctx, 'history', t('History window with screenshots and copied text', '历史记录窗口：截图与复制的文字'))}<figcaption><b>${t('Full-text & image search', '全文与截图检索')}</b> ${t('Search all captured text, including text inside screenshots, with configurable retention and local AES-256 encryption.', '支持检索全部历史文本及截图内的文字内容，保留时长与本地 AES-256 加密均可按需配置。')}</figcaption></figure>
    <figure>${picture(ctx, 'settings', t('Action bar settings with a list of actions to reorder', '动作栏设置：可拖动排序的动作列表'))}<figcaption><b>${t('Customizable action bar', '自定义动作栏')}</b> ${t('Reorder actions by dragging and enable only the buttons your workflow requires.', '支持拖拽调整动作顺序，按需启停各项功能按钮。')}</figcaption></figure>
  </div>
</section>

<section class="services">
  <h2>${t('Connect your preferred services', '灵活接入各类服务')}</h2>
  <p class="sentence">${services(ctx)}</p>
  <p class="note">${t('Every service is configurable. Apple Translation, Apple Vision, macOS voices and local models run offline without API keys. Added keys are stored in the macOS Keychain, and requests go directly from your Mac to the provider.', '各项服务均可自由切换。Apple 翻译、Apple Vision、macOS 系统语音及本机模型完全离线运行，无需 API 密钥；其余服务密钥保存于 macOS 钥匙串，请求由本机直连服务商。')}</p>
</section>

<section class="split plugins-demo">
  <div>
    <h2>${t('Extensible in ten lines of text', raw('轻量插件系统，<wbr>十行即可扩展'))}</h2>
    <p>${t('Each plugin is a single readable text file defining a link, AI prompt or script. Scripts run in a macOS sandbox by default; network, file access or control of other apps must be declared in the file and approved by you.', '每个插件均为单个可读文本文件，支持链接、AI 提示词或脚本动作。脚本默认在系统沙盒内运行；需要联网、访问文件或控制其他应用时，须在文件中声明并经用户同意。')}</p>
    <p class="note">${t('Also integrates with Apple Shortcuts, exposing Translate, Ask AI, Save to Notes, Redact Image and Open Screen Brush actions.', '同时提供「快捷指令」集成，支持直接调用翻译、AI 提问、保存笔记、图片脱敏与屏幕画笔。')}</p>
    ${muse && html`<ul class="plugins">${pluginRow(ctx, muse)}</ul>`}
    <p class="pair"><a class="button quiet" href="${path('/plugins')}">${t('Browse all plugins', '浏览全部插件')}</a> <a href="${path('/plugins/guide')}">${t('Plugin documentation', '插件开发文档')}</a></p>
  </div>
  <div class="desk" data-film><div class="scene" data-scene="muse" inert>
    <article class="window chat">${lights}<p class="from">${t('Nora Lind', '林夏')}</p><p class="theirs"><mark>${t('A shiba napping in fresh snow, in watercolor, with plenty of white space around it.', '一只在新雪里打盹的柴犬，水彩风格，四周多留白。')}</mark></p></article>
    ${more(ctx, 'send', ['send', t('Send to Muse', '发送到 Muse')])}
    <div class="result">${picture(ctx, 'muse', t('The sentence in the message field of Muse, ready to send', '这句话已填入 Muse 的输入框，等待发送'))}</div>
  </div></div>
</section>

<section class="split agent-demo">
  <div>
    <h2>${t('Local coding agent bridge', '本地 AI 编程智能体桥接')}</h2>
    <p>${t('Allows Claude Code, Codex, Cursor and other local agents to request selected text or a screen region over a local socket. Disabled by default; every capture requires explicit user selection and confirmation, with secrets redacted automatically.', '支持通过本地通道向 Claude Code、Codex、Cursor 等编程智能体提供当前划选文本或圈选截图。该功能默认关闭，每次屏幕采集均需手动圈选并确认发送，敏感内容自动脱敏。')}</p>
  </div>
  <pre class="terminal"><code><b>${t('you', '你')}</b>    ${t('why is this dialog blank? look at my screen', '这个弹窗为什么是空的？查看当前屏幕区域')}
<b>agent</b>  popagent request_capture
<i>${t('PopAllInOne opens Screen Brush for you to circle a region and click Send.', 'PopAllInOne 呼出屏幕画笔，圈选区域并点击「发送」。')}</i>
<b>agent</b>  ${t('The title renders but the body has zero height.', '标题已渲染，但正文容器高度为 0。')}
       ${t('Fixing Dialog.swift, line 48.', '正在修改 Dialog.swift 第 48 行。')}</code></pre>
</section>

<section class="windows" id="windows">
  <div class="section-head">
    <h2>Windows <span class="preview">${t('Preview', '预览版')}</span></h2>
    <p>${t('A native Windows 11 app for x64 and ARM64, with the same action bar, Screen Brush, offline text recognition, translation, AI, notes, history and plugins. It is still being tested, and there is no public download yet.', '适用于 Windows 11 的原生应用，支持 x64 与 ARM64，同样提供动作栏、屏幕画笔、离线取字、翻译、AI、笔记、历史记录与插件。该版本仍在测试，暂未提供公开下载。')}</p>
  </div>
  <div class="wall">
    <figure>${picture(ctx, 'windows-bar', t('The action bar beside selected text in Microsoft Edge on Windows', 'Windows 上的 Microsoft Edge 中，动作栏显示在所选文字旁'))}<figcaption><b>${t('Select text in any app', '在任意应用中划选文字')}</b> ${t('The bar opens beside the selection, or press', '动作栏在选区旁打开，也可按')} ${keys('Alt', 'Shift', 'P')}</figcaption></figure>
    <figure>${picture(ctx, 'windows-translation', t('The translation of the selected text in Microsoft Edge on Windows', 'Windows 上的 Microsoft Edge 中，所选文字的译文'))}<figcaption><b>${t('Answers where you are reading', '结果就在原处')}</b> ${t('Translations and AI answers open next to the text. Keys are stored in Windows Credential Manager.', '译文与 AI 回答直接显示在文字旁，密钥保存于 Windows 凭据管理器。')}</figcaption></figure>
  </div>
  <p class="under"><a href="${path('/download')}#windows">${t('What works and how to try it', '功能范围与试用方法')}</a></p>
</section>

<section class="faq" id="faq">
  <h2>${t('Questions', '常见问题')}</h2>
  <div>${faq.map(([q, a]) => html`<details><summary>${q}</summary><p>${a}</p></details>`)}</div>
</section>

${templates(ctx)}

<section class="final sky">
  <h2>${t(raw('<span>No account.</span> <span>No tracking.</span> <span>Open source.</span>'), '无需账号，无追踪，免费开源。')}</h2>
  ${get(ctx)}
  <p class="note">${t('Panels on this page are recreated from the app. Its windows, the Windows preview, the macOS dictionary popup, Apple Notes and Muse are real screenshots; ChatGPT is drawn for illustration. Names, sites and numbers are fictional.', '本页交互面板按应用原样重建；应用窗口、Windows 预览版、macOS 词典弹窗、Apple 备忘录与 Muse 均为实机截图，ChatGPT 界面为示意图。示例中的姓名、网站与号码均为虚构。')} <a href="${path('/privacy')}">${t('Privacy & data handling', '隐私与数据处理说明')}</a></p>
</section>`
  })
}

/** Install page: the three setup steps, each with a visual reference. */
export function download(ctx) {
  const { t, path, release, repo } = ctx
  return layout(ctx, {
    title: t('Install', '下载与安装'), page: 'install',
    description: t('Download PopAllInOne for Mac, move it to Applications, grant Accessibility access and select text in any app.', '下载 PopAllInOne for Mac，移至「应用程序」，授予辅助功能权限即可开始使用。'),
    body: html`
<div class="install-head">
  <img src="${ctx.asset('icon-512.png')}" width="128" height="128" alt="">
  <h1>${t('Install & set up.', '下载与配置指南')}</h1>
  ${get(ctx)}
  <p class="note">${t('This download is for Mac. The Windows preview has no public download yet.', '此处下载的是 Mac 版。Windows 预览版暂未提供公开下载。')}</p>
</div>
<ol class="steps">
  <li>
    <div><h2>${t('Move to Applications', '移至「应用程序」')}</h2>
    <p>${t('Open the downloaded DMG and drag PopAllInOne into the Applications folder, then launch it from Applications.', '打开下载的 DMG 文件，将应用图标拖入「应用程序」文件夹，随后从「应用程序」中启动。')}</p>
    <p class="note">${t('Every release is code-signed and Apple-notarized, so macOS asks for confirmation only on first launch.', '每个正式版本均经过代码签名与 Apple 公证，仅在首次启动时弹出系统确认提示。')}</p></div>
    <div class="desk"><div class="dmg" role="img" aria-label="${t('The install window: the PopAllInOne icon, an arrow and the Applications folder', '安装窗口：PopAllInOne 图标、箭头和「应用程序」文件夹')}">
      <p><i></i><i></i><i></i><img src="${ctx.asset('icon-32.png')}" width="16" height="16" alt="">PopAllInOne</p>
      <img src="${ctx.asset('media/dmg.webp')}" width="1320" height="840" alt="">
      <span class="app"><img src="${ctx.asset('icon-512.png')}" width="112" height="112" alt="">PopAllInOne</span>
      <span class="folder"><svg viewBox="0 0 112 112" aria-hidden="true"><path d="M8 30a8 8 0 0 1 8-8h26l10 10h44a8 8 0 0 1 8 8v46a8 8 0 0 1-8 8H16a8 8 0 0 1-8-8z" fill="#2f86e0"/><path d="M8 44h96v42a8 8 0 0 1-8 8H16a8 8 0 0 1-8-8z" fill="#5fb0ff"/><path d="M42 82l14-28 14 28M47 73h18" fill="none" stroke="#2f86e0" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/></svg>${t('Applications', '应用程序')}</span>
    </div></div>
  </li>
  <li>
    <div><h2>${t('Grant text-reading access', '授予辅助功能权限')}</h2>
    <p>${t('macOS requires explicit authorization before an app can read selected text. The onboarding guide opens the matching System Settings pane and proceeds automatically once granted.', 'macOS 要求在获得用户授权后，应用方可读取所选文本。首次启动引导会自动打开「系统设置」对应页面，授权后自动进入下一步。')}</p>
    <p>${t('On macOS 27.3 and later, this pane is named System & App Protection Override: click +, select PopAllInOne, choose Override System Protections, and confirm each prompt.', '在 macOS 27.3 及以上版本中，该页面名为「系统与App保护覆盖」：点击 + 选择 PopAllInOne，再选择「覆盖系统保护」并逐条确认。')} <a href="${path('/')}#faq">${t('About this prompt', '了解提示说明')}</a></p>
    <p>${t('On macOS 27.0 to 27.2 it is Device Control and Data Access, and on earlier versions Accessibility; toggle the switch on.', 'macOS 27.0 至 27.2 对应「设备控制和数据访问」，更早版本对应「辅助功能」，开启开关即可。')}</p>
    <p class="note">${t('Screen Recording permission is requested later, only when using Screen Brush.', '「屏幕录制」权限仅在首次使用屏幕画笔时申请。')}</p></div>
    <div>${picture(ctx, 'guide', t('The welcome guide, showing PopAllInOne in the System & App Protection Override list', '欢迎引导，图中「系统与App保护覆盖」列表包含 PopAllInOne'))}</div>
  </li>
  <li>
    <div><h2>${t('Select text to begin', '划选文本即可使用')}</h2>
    <p>${t('Drag across any text in any app and release to display the action bar at your pointer. PopAllInOne runs quietly in the menu bar.', '在任意应用中划选文本并松开鼠标，动作栏即会显示于指针旁；应用常驻系统菜单栏。')}</p>
    <p class="note">${t('For unselectable content, press', '遇到无法选中的内容，可按')} ${keys('⌥', 'S')} ${t('to activate Screen Brush.', '启动屏幕画笔。')}</p></div>
    ${selecting(ctx)}
  </li>
</ol>
<section class="facts">
  <h2>${t('System & technical notes', '其他说明')}</h2>
  <dl>
    <div><dt>${t('Requirements', '系统要求')}</dt><dd>${t('macOS 14 or later, Apple silicon and Intel', 'macOS 14 及以上，支持 Apple 芯片与 Intel')}</dd></div>
    <div><dt>${t('Updates', '版本更新')}</dt><dd>${t('With automatic updates enabled, the app checks and installs releases automatically while preserving settings, history and permissions.', '开启自动更新后，应用会自动检测并安装新版本，同时保留设置、历史记录与权限。')} <a href="${path('/changelog')}">${t('Changelog', '更新日志')}</a></dd></div>
    <div><dt>${t('Uninstall', '卸载方式')}</dt><dd>${t('Quit PopAllInOne from Settings and move the app to the Trash. Settings and history are stored in', '在设置中退出应用后，将其移至废纸篓即可。配置与历史数据位于')} <code>~/Library/Application Support/PopAllInOne</code></dd></div>
    ${release?.sha256 && html`<div><dt>SHA-256</dt><dd><code>${release.sha256}</code></dd></div>`}
    <div><dt>${t('Build from source', '从源码构建')}</dt><dd>${t('Requires Xcode.', '需要安装 Xcode。')}<pre><code>git clone https://github.com/${repo}
cd popallinone/macos
./Scripts/bundle_app.sh</code></pre></dd></div>
  </dl>
</section>
<section class="facts" id="windows">
  <h2>Windows <span class="preview">${t('Preview', '预览版')}</span></h2>
  <dl>
    <div><dt>${t('Status', '当前状态')}</dt><dd>${t('In testing. The preview is not signed and does not update itself, and there is no public download yet.', '测试中。预览版尚未签名，不支持自动更新，暂未提供公开下载。')}</dd></div>
    <div><dt>${t('Requirements', '系统要求')}</dt><dd>${t('Windows 11, x64 or ARM64', 'Windows 11，支持 x64 与 ARM64')}</dd></div>
    <div><dt>${t('Try it now', '现在试用')}</dt><dd>${t('Build it from source with the', '按照')} <a href="https://github.com/${repo}/blob/main/DEVELOPMENT.md#6-windows">${t('Windows instructions', 'Windows 构建说明（英文）')}</a>${t('.', '从源码构建。')}</dd></div>
    <div><dt>${t('Shortcuts', '快捷键')}</dt><dd>${keys('Alt', 'Shift', 'P')} ${t('action bar', '动作栏')} · ${keys('Alt', 'Shift', 'S')} ${t('Screen Brush', '屏幕画笔')} · ${keys('Alt', 'Shift', 'H')} ${t('History', '历史记录')}</dd></div>
    <div><dt>${t('Mac only', '仅限 Mac')}</dt><dd>${t('Apple Translation, Apple Vision, Apple Notes, Bear, Shortcuts, iCloud sync, and Shell and AppleScript plugins. Windows reads text with PP-OCRv6 on your PC.', 'Apple 翻译、Apple Vision、Apple 备忘录、Bear、快捷指令、iCloud 同步，以及 Shell 与 AppleScript 插件。Windows 版使用 PP-OCRv6 在本机识别文字。')}</dd></div>
    <div><dt>${t('Good to know', '使用须知')}</dt><dd>${t('Some apps give out their text only through a simulated copy, which can leave it in the clipboard history (Win+V). You can turn that off. Programs that run as administrator may not give out their text.', '部分应用只能通过模拟复制取词，所选文字可能留在剪贴板历史记录（Win+V）中，该功能可关闭。以管理员身份运行的窗口可能无法取词。')}</dd></div>
  </dl>
</section>
${templates(ctx)}`
  })
}
