// The home page. Its demos are real: the bar, the note and the brush are driven by public/site.js.
import { readFileSync } from 'node:fs'
import { html, raw, icon } from './html.js'
import { layout, pluginRow } from './views.js'

const keys = (...k) => html`<span class="keys">${k.map(x => html`<kbd>${x}</kbd>`)}</span>`

const PLUGIN = `paio 1
id: github-search
name: GitHub Search
description: Search the selection on GitHub
author: PopAllInOne
version: 1.0.0
icon: kubai:git-branch

--- open
https://github.com/search?q={text}`

/** What the app found in the demo pictures. Written by SiteMediaTests.swift, see tools/media/README.md. */
const demo = JSON.parse(readFileSync(new URL('demo.json', import.meta.url), 'utf8'))

const picture = (ctx, name, alt) => { const file = `${name}-${ctx.lang}`, [width, height] = demo.sizes[file]; return html`<img src="${ctx.asset(`media/${file}.webp`)}" width="${width}" height="${height}" alt="${alt}" loading="lazy">` }

// The app's panels, rebuilt with its own icons and measurements (CapsuleAndCardsViews.swift, TranslationPopoverView.swift). public/site.js brings them
// to life. To compare: SiteMediaTests.swift saves photos of the real ones as tools/media/out/ref-*.png.
const button = (name, label, act, text = '') => html`<button type="button" data-act="${act}" aria-label="${label}" title="${label}">${icon(name, 15, 2.2)}${text}</button>`
const small = (name, label, act) => html`<button type="button" class="tool" data-act="${act}" aria-label="${label}" title="${label}">${icon(name, 13, 1.85)}</button>`
const bar = ({ t }, plain = false) => html`<div class="bar" role="toolbar" aria-label="${t('Action bar', '动作栏')}">
  ${button('copy', t('Copy', '复制'), 'copy')}${button('languages', t('Translate', '翻译'), 'translate')}${plain ? button('bookmark', t('Save', '收藏'), 'save') : html`<span class="slot">${button('bookmark', t('Save', '收藏'), 'save', t('Save', '收藏'))}</span>`}${button('sparkles', t('Ask AI', '问 AI'), 'ai', t('Ask AI', '问 AI'))}${button('more-horizontal', t('More actions', '更多动作'), 'more')}
</div>`
const ocrCard = ctx => html`<div class="glass ocr"><header>${small('image', ctx.t('Switch to a screenshot card', '转为图片卡'), 'image')}${small('x', ctx.t('Close', '关闭'), 'close')}</header><p data-text></p><footer>${bar(ctx)}</footer></div>`
const shotCard = (ctx, src = '') => html`<div class="glass shot"><header><button type="button" class="pill" data-act="redact"><span>${icon('eraser', 12, 1.85)}${ctx.t('Redact', '打码')}</span><span>${icon('shield-alert', 12, 1.85)}<b></b></span></button>${small('pin', ctx.t('Keep on the desktop', '钉在桌面'), 'pin')}${small('x', ctx.t('Close', '关闭'), 'close')}</header>
  <div class="view"><canvas data-shot role="img" aria-label="${ctx.t('Screenshot', '截图')}"${src && raw(` data-src="${src}"`)}></canvas></div><footer data-actions>${bar(ctx, true)}</footer>
  <footer data-editor hidden><div class="tools">${[['mask', ctx.t('Mask', '遮盖')], ['mosaic', ctx.t('Mosaic', '马赛克')], ['box', ctx.t('Box', '红框')]].map(([tool, label], i) => html`<button type="button" data-tool="${tool}" aria-pressed="${i === 0}">${label}</button>`)}${small('undo-2', ctx.t('Undo', '撤销'), 'undo')}<button type="button" class="plain" data-act="cancel">${ctx.t('Cancel', '取消')}</button><button type="button" class="prime" data-act="apply">${ctx.t('Apply', '应用')}</button></div></footer></div>`
const chips = (from, to) => html`<span class="chip-text"><b data-from>${from}</b> <i>▾</i></span><i class="to">→</i><span class="chip-text"><b data-to>${to}</b> <i>▾</i></span>`
const translateCard = ({ t }, { from, to, source, text, other } = {}) => html`<div class="glass translate"><header>${chips(from, to)}<span class="chip-text engine">${t('Google Translate', 'Google 翻译')} <i>▾</i></span>${small('pin', t('Keep open', '固定'), 'pin')}${small('x', t('Close', '关闭'), 'close')}</header>
  <p class="source">${icon('chevron-right', 11, 1.85)}<b>${t('Original', '原文')}</b><span data-source>${source}</span></p><p data-text aria-live="polite">${text}</p>
  <button type="button" class="source" data-act="other">${icon(other ? 'chevron-down' : 'chevron-right', 11, 1.85)}<b>${t('Apple Translation', 'Apple 翻译')}</b></button>${other && html`<p class="other">${other}</p>`}
  <footer>${small('volume', t('Read aloud', '朗读'), 'speak')}<button type="button" class="word" data-act="back">${t('Back', '回译')}</button>${small('text-search', t('Explain in context', '在句中解释'), 'explain')}<button type="button" class="plain" data-act="copy">${icon('copy', 13, 1.85)}${t('Copy', '复制')}</button></footer></div>`
const templates = ctx => html`<template id="bar">${bar(ctx)}</template><template id="ocr">${ocrCard(ctx)}</template><template id="shot">${shotCard(ctx)}</template><template id="translate">${translateCard(ctx)}</template><template id="icons">${['external-link', 'mail', 'clock', 'calculator', 'code', 'lock', 'calendar', 'plane', 'ruler'].map(name => html`<i data-icon="${name}">${icon(name, 15, 2.2)}</i>`)}</template>`
const cursor = raw('<svg class="cursor" viewBox="0 0 24 24" width="24" height="24" aria-hidden="true"><path d="M5 2v17.2l4.3-4 2.6 6.1 3-1.3-2.6-6h5.9z"/></svg>')
const replay = ({ t }) => html`<button type="button" class="replay" data-replay>${icon('rotate-ccw', 15)}${t('Play again', '再看一遍')}</button>`
const lights = raw('<span class="lights" aria-hidden="true"><i></i><i></i><i></i></span>')

/** A message on the desk; site.js selects its sentence, and visitors can too. */
const selecting = ctx => {
  const { t } = ctx
  return html`<div class="desk opening" data-select>
  <article class="window mail">${lights}
    <h2>${t('Friday in Kyoto', '发布时间调整')}</h2><p class="from">${t('Haruka Mori', 'Sarah Kim')}</p>
    <p>${t('ミアさん、', 'Hi all,')}</p>
    <p data-line data-from="${t('Japanese', 'English')}" data-to="${t('English', '简体中文')}" data-translation="${t('Rain is forecast tomorrow, so we’ll meet at the north exit of the station instead.', '我们把发布改到周四，好让团队完成安全审查。')}">${t('明日は雨の予報なので、集合場所を駅の北口に変更します。', 'We’re moving the launch to Thursday so the team can finish the security review.')}</p>
    <p>${t('夕食の予算は一人 3 * 248 + 56 円です。', 'Launch dinner is 3 * 248 + 56 in total.')}</p>
  </article>
  ${cursor}${replay(ctx)}
</div>`
}

/**
 * What a selection can become: four short films that need no script. They play when their radio button is chosen, and without motion each shows its last
 * frame. `mark` is the selected text, `.visit` comes and goes, and `.late` comes last (see "Scenes" in site.css).
 */
const strip = status => html`<p class="glass strip visit">${icon('x', 11, 1.85)}<i class="spin"></i>${status}</p>`
const field = (before, after, status) => html`<div class="field"><p><span class="was"><mark>${before}</mark></span><span class="late">${after}</span></p>${strip(status)}</div>`
const scenes = ctx => {
  const { t } = ctx
  return [
    ['read', t('Read it', '看明白'), t('Translations from several engines, one under the other. Edit the original, or type your own.', '几个引擎的译文上下排开，方便对照。原文可以改，也可以自己输入。'), html`
      <article class="window doc">${lights}<p class="from">${t('Ciencia · Revista Marea', 'Science · The Tidal Review')}</p><h3>${t('El animal que piensa con los brazos', 'The animal that thinks with its arms')}</h3>
        <p><mark>${t('Un pulpo tiene unos 500 millones de neuronas, y la mayoría están en sus brazos.', 'An octopus has about 500 million neurons, and most of them are in its arms.')}</mark> ${t('Cada brazo puede explorar por su cuenta.', 'Each arm can explore on its own.')}</p></article>
      <div class="visit">${bar(ctx)}</div>
      ${translateCard(ctx, {
        from: t('Español', 'English'), to: t('English', '简体中文'), source: t('Un pulpo tiene unos 500 millones de neuronas, y la mayoría…', 'An octopus has about 500 million neurons, and most of them…'),
        text: t('An octopus has about 500 million neurons, and most of them are in its arms.', '章鱼约有 5 亿个神经元，其中大部分位于腕足中。'), other: t('An octopus has some 500 million neurons, most of them in the arms.', '一只章鱼大约有 5 亿个神经元，大多数都在它的腕上。') })}`],
    ['ask', t('Ask about it', '问清楚'), t('Type your own question. It goes to Claude, ChatGPT or a model on your Mac along with the selected text.', '输入你自己的问题，连同选中的文字一起发给 Claude、ChatGPT 或本机模型。'), html`
      <article class="window doc">${lights}<p class="from">${t('Lease agreement.pdf', '租房合同.pdf')}</p><h3>${t('6. Ending the lease', '六、提前解约')}</h3>
        <p><mark>${t('Either party may end this lease early with 60 days’ written notice to the other.', '任何一方提前解除本合同，须提前 60 日书面通知对方。')}</mark> ${t('The deposit is returned within 14 days of the final inspection.', '押金于验房后 14 日内退还。')}</p></article>
      <div class="glass question visit"><p>${t('I want to move out on March 1. When do I have to tell them?', '我想 3 月 1 日搬走，最晚哪天通知？')}</p><footer><b>${icon('sparkles', 12, 1.85)}Claude</b><span>${t('80 characters', '27 字')}</span>${icon('circle-arrow-up', 22, 1.6)}</footer></div>
      <div class="glass answer"><header>${icon('sparkles', 14, 1.85)}<b>Claude</b>${small('pin', t('Keep open', '固定'), 'pin')}${small('x', t('Close', '关闭'), 'close')}</header><p class="mine">${t('I want to move out on March 1. When do I have to tell them?', '我想 3 月 1 日搬走，最晚哪天通知？')}</p>
        <p data-text><b>${t('By December 31.', '最晚 12 月 31 日。')}</b><br>${t('That is 60 days before March 1. It has to be in writing, so a phone call is not enough.', '从 3 月 1 日往前数 60 天就是这一天。合同要求书面通知，只打电话不算。')}</p></div>`],
    ['fix', t('Fix it', '改通顺'), t('Proofread, polish or shorten what you are writing. The result goes straight back in, and ⌘Z undoes it.', '在输入框里纠错、润色或精简，结果直接写回原处，按 ⌘Z 就能撤销。'), html`
      <article class="window compose">${lights}<p class="from">${t('To: Claire Dubois', '收件人：陈思远')}</p><p class="from">${t('Subject: Files for Friday', '主题：周五要用的文件')}</p>
        ${field(t('Thanks for you’re patience, we recieved the files yesterday and will send them back untill Friday.', '谢谢你的耐心等侯，文件昨天以经收到了，我们周五前在发还给你。'),
          html`${t('Thanks for ', '谢谢你的耐心等')}<em>${t('your', '候')}</em>${t(' patience, we ', '，文件昨天')}<em>${t('received', '已')}</em>${t(' the files yesterday and will send them back ', '经收到了，我们周五前')}<em>${t('by', '再')}</em>${t(' Friday.', '发还给你。')}`, t('Proofread', '纠错'))}</article>
      <p class="caps late">${keys('⌘', 'Z')} ${t('and the original is back', '一按就变回原样')}</p>`],
    ['send', t('Send it in their language', '换种语言发出去'), t('Write in your own language. One shortcut replaces the selected text with the translation, without opening a window.', '先用母语写，按一下快捷键，选中的文字就换成译文，中间不弹窗口。'), html`
      <article class="window compose chat">${lights}<p class="from">Claire Dubois</p>
        <p class="theirs">${t('Bonjour ! Le contrat est-il prêt ?', 'Hi! Is the contract ready?')}</p>
        ${field(t('Almost. You will have it by noon on Thursday.', '快好了，周四中午前发给你。'), t('Presque. Vous l’aurez jeudi avant midi.', 'Almost. You’ll have it by noon on Thursday.'), t('Translating into Français…', '正在翻译成 English…'))}</article>`]
  ]
}

/** Small things around a selection, each shown by one enlarged piece of the app. */
const extras = ctx => {
  const { t } = ctx, menu = lines => html`<div class="table">${lines.map(([a, b]) => html`<span>${a}</span><span>${b}</span>`)}</div>`
  const drinks = t([['抹茶ラテ', 'Matcha latte', '520'], ['ほうじ茶', 'Roasted tea', '380'], ['柚子ソーダ', 'Yuzu soda', '450']], [['抹茶ラテ', '抹茶拿铁', '520'], ['ほうじ茶', '焙茶', '380'], ['柚子ソーダ', '柚子苏打', '450']])
  return [
    ['wide board', html`${menu(drinks.map(d => [d[0], d[2]]))}${icon('arrow-right', 22)}${menu(drinks.map(d => [d[1], d[2]]))}`, t('Translate an image', '图片里的字，原位翻译'), t('The translation replaces the original text in a new image.', '译文放在原文的位置，直接生成一张新图。')],
    ['wide sheet', html`<table><tr><th></th><th>A</th><th>B</th><th>C</th></tr>${t([['Trail', 'Miles', 'Climb'], ['Bumpass Hell', '2.6', '300 ft'], ['Lassen Peak', '5.1', '2,000 ft']], [['步道', '里程', '爬升'], ['邦帕斯地热谷', '4.2 km', '90 m'], ['拉森峰', '8.2 km', '610 m']]).map((r, i) => html`<tr><th>${i + 1}</th>${r.map(c => html`<td>${c}</td>`)}</tr>`)}</table>`, t('A table stays a table', '截图里的表格，粘贴后还是表格'), t('Extract it from a screenshot and paste it into a spreadsheet, rows and columns intact. macOS 26 or later.', '从截图里提取，粘贴进电子表格，行列不乱。需要 macOS 26 及以上。')],
    ['note-file', html`<pre><b># ${t('How to read a trail map', '怎么看懂步道地图')}</b>

${t('Contour lines join points of\nequal height.', '等高线把高度相同的点\n连在一起。')}

| ${t('Color', '颜色')} | ${t('Meaning', '含义')} |
| --- | --- |
| ${t('Brown', '棕色')} | ${t('Contours', '等高线')} |</pre>`, t('A link becomes a note', '一个网址，存成一篇笔记'), t('Select a link and click Save. The article is saved as Markdown, with its formulas, code and tables.', '选中网址点「收藏」，正文连同公式、代码和表格都存成 Markdown。')],
    ['speech', html`<p class="glass">${icon('pause', 15, 2)}<b>1.25×</b>${icon('x', 12, 1.85)}</p>`, t('Have it read to you', '读给你听'), t('Pause, stop or play at up to 2× speed.', '随时暂停或停止，最快可以调到 2 倍速。')],
    ['quiet-site', html`<p class="glass"><span>${icon('circle-pause', 14)}${t('Pause Auto-Popup for 15 Minutes', '暂停自动弹出 15 分钟')}</span><b>${icon('globe', 14)}${t('Disable Auto-Popup on figma.com', '在 figma.com 停用自动弹出')}</b></p>`, t('Out of the way when you want', '哪里不需要，就在哪里关掉'), t('Switch it off for one app or one website. Where an app has its own toolbar, the action bar moves aside.', '可以只在某个 App 或网站停用。App 自带工具栏时，动作栏会让到一边。')]
  ]
}

/** Every service the app can work with, as a sentence to play with. Its lines are fixed, because site.js keeps swapping the services. */
const services = ({ t }) => {
  const pick = (label, options) => html`<select aria-label="${label}">${options.map(o => html`<option>${o}</option>`)}</select>`
  const http = t('your own HTTP service', '你的 HTTP 接口')
  const translate = pick(t('Translate with', '翻译'), [t('Google Translate', 'Google 翻译'), t('Apple Translation', 'Apple 翻译'), 'DeepL', t('your AI', '你的 AI'), t('Hy-MT3 on this Mac', '本机 Hy-MT3'), http])
  const ask = pick(t('Ask', '提问'), ['Claude', 'ChatGPT', 'Claude Code', 'Codex', 'Gemini', 'Anthropic API', t('any OpenAI-compatible API', 'OpenAI 兼容接口'), t('Ollama on this Mac', '本机 Ollama')])
  const search = pick(t('Search with', '搜索'), ['Google', t('any search site', '任意网站的搜索页'), 'Brave', 'Tavily', 'Exa', 'Serper', 'Firecrawl', 'SearXNG'])
  const read = pick(t('Extract text with', '认字'), ['Apple Vision', t('a vision model', '视觉大模型'), t('Baidu OCR', '百度 OCR'), 'Tesseract', 'PaddleOCR'])
  const speak = pick(t('Speak with', '朗读'), [t('macOS voices', 'macOS 语音'), t('Kokoro on this Mac', '本机 Kokoro'), t('an OpenAI-compatible speech API', 'OpenAI 兼容语音接口')])
  const save = pick(t('Save to', '存到'), [t('Apple Notes', 'Apple 备忘录'), 'Obsidian', 'Notion', 'Logseq', 'Bear', t('Markdown files', 'Markdown 文件')])
  return t(html`<span><span>Translate with ${translate},</span> <span>ask ${ask},</span></span> <span><span>search ${search}.</span> <span>Read text off the screen with ${read},</span></span> <span><span>listen with ${speak}</span> <span>and keep notes in ${save}.</span></span>`,
    html`<span><span>翻译用 ${translate}，</span><span>提问找 ${ask}，</span></span><span><span>搜索用 ${search}。</span><span>屏幕认字交给 ${read}，</span></span><span><span>朗读用 ${speak}，</span><span>笔记存进 ${save}。</span></span>`)
}

/** The main button. Until the first release there is nothing to download, and it says so. */
const get = ctx => {
  const { t, release, repo, path } = ctx
  return html`<div class="get">
    <a class="button large" href="${release?.url ?? `https://github.com/${repo}`}">${icon(release ? 'download' : 'code', 18)}${release ? t('Download for Mac', '下载 Mac 版') : t('Get the source', '获取源代码')}</a>
    <p class="note">${release ? html`${release.version} · ${(release.bytes / 1e6).toFixed(0)} MB · ` : html`${t('The first signed release is on its way.', '首个签名安装包即将发布。')}<br>`}${t('macOS 14 or later', 'macOS 14 及以上')}${ctx.pathname === '/download' ? '' : html`<br><a href="${path('/download')}">${t('How to install', '查看安装步骤')}</a>`}</p>
  </div>`
}

export function home(ctx, plugins) {
  const { t, path } = ctx, films = scenes(ctx)
  const faq = [
    [t('Is it really free?', '真的免费吗？'), t('Yes. There is no paid version, and the source is public under GPL-3.0. Online services you connect, such as DeepL or an AI provider, bill you directly.', '是的。没有付费版，源代码以 GPL-3.0 协议公开。你自己接入的在线服务（如 DeepL 或各家 AI）由服务商直接收费。')],
    [t('Why does it need Accessibility and Screen Recording access?', '为什么需要「辅助功能」和「屏幕录制」权限？'), t('Accessibility lets it read the text you select and replace it in place. Screen Recording is needed only for Screen Brush and screenshots. You can use the app with just the first one.', '「辅助功能」用来读取选中的文字，并把替换结果写回去。「屏幕录制」只用于屏幕画笔和截图。只开启前者也能使用。')],
    [t('Why does macOS 27.3 show such a strong warning?', '为什么 macOS 27.3 的警告这么吓人？'), t('It lists everything an app with this access could do, and most apps that work across your other apps get the same warning. macOS now calls this permission System & App Protection Override. PopAllInOne uses it to read what you select and replace it in place. It does not log what you type, and the source is public. Access you granted before 27.3 stays on.', '警告列出的是拥有这项权限的 App 能做的所有事，大多数跨 App 工作的软件都会触发同样的提示。这项权限现在叫「系统与App保护覆盖」。PopAllInOne 用它读取你选中的文字、写回替换结果，不记录键盘输入，源代码也是公开的。27.3 之前给过的权限继续有效。')],
    [t('Can I use it without AI?', '不用 AI 可以吗？'), t('Yes. Copying, text transforms, content recognition, text extraction, screenshots and redaction all work offline. So does Apple Translation on macOS 26 or later.', '可以。复制、文本转换、内容识别、提取文字、截图和打码都能离线使用。macOS 26 及以上还能离线使用 Apple 翻译。')],
    [t('How do I stop it from popping up in one app or on one website?', '怎么让它在某个 App 或网站里不弹出？'), t('Open the ••• menu on the action bar and turn it off for that app, or only for the website you are on. You can also set it to appear only when you press ⌥⌘P.', '打开动作栏的 ••• 菜单，可以为当前 App 停用，也可以只为当前网站停用。还可以设为只在按下 ⌥⌘P 时显示。')],
    [t('How do I update it?', '怎么更新？'), t('Once you allow automatic updates, the app checks for new versions and installs them on its own. To check right away, open Settings › About. Your settings, history and permissions are kept.', '你同意自动更新后，App 会自行检查并安装新版本。想马上检查，打开「设置 › 关于」。设置、历史记录和权限都会保留。')]
  ]
  return layout(ctx, {
    title: t('PopAllInOne: select text on your Mac and act on it', 'PopAllInOne：在 Mac 上选中文字，下一步就弹出来'), page: 'home',
    description: t('A free, open-source Mac app. Select text or draw on your screen, and copy, translate, search, AI, notes and plugins appear at your pointer.', '免费开源的 Mac App。选中文字或在屏幕上画一笔，复制、翻译、搜索、AI、笔记和插件就出现在指针旁。'),
    body: html`
<section class="hero sky" data-select>
  <h1><span class="picked" data-line data-from="${t('English', '简体中文')}" data-to="${t('Español', 'English')}" data-translation="${t('Selecciona texto en cualquier sitio.', 'Select text anywhere,')}">${t('Select text anywhere.', '选中任意文字，')}</span> <span class="then">${t('The next step pops up.', '下一步就弹出来。')}</span></h1>
  <p class="lead">${t('Copy, translate, search, ask AI, take a note or run your own plugin, right at the pointer, in any Mac app. ', '复制、翻译、搜索、问 AI、记笔记，或运行你自己的插件，在任意 Mac App 里都能在指针旁直接完成。')}<span class="try">${t('Select any text on this page to try it.', '在本页随便选段文字试试。')}</span></p>
  ${get(ctx)}
  ${cursor}${replay(ctx)}
</section>

<section class="scenes">
  <fieldset><legend><h2>${t('Selected. Now what?', '选中了，然后呢？')}</h2></legend>
    ${films.map(([id, title, text], i) => html`<label><input type="radio" name="scene" value="${id}"${i === 0 && raw(' checked')}><b>${title}</b><span>${text}</span></label>`)}
  </fieldset>
  <div class="desk">${films.map(([id, , , film]) => html`<div class="scene ${id}" inert>${film}</div>`)}</div>
</section>

<section class="split note-demo">
  <div>
    <h2>${t('It knows what you selected', raw('它看得懂<wbr>你选的是什么'))}</h2>
    <p>${t('Click a marked item. The answer is already on the action bar, worked out offline on your Mac.', '点一下带标记的内容，答案就在动作栏上，全部在本机离线算出。')}</p>
    <p class="note">${t('Links, emails, phone numbers, file paths, colors, math, timestamps, JSON, JWT, Base64, URL encoding, cron schedules and code. On macOS 26 or later, dates, addresses, flights, packages and units too.', '链接、邮箱、电话、文件路径、颜色、算式、时间戳、JSON、JWT、Base64、URL 编码、Cron 表达式和代码。macOS 26 及以上还有日期、地址、航班、快递单号和单位。')}</p>
  </div>
  <div class="paper" data-note>
    <p>${t('Launch dinner is', '庆功宴一共')} <button type="button">3 * 248 + 56</button>${t(', split four ways.', '，四个人平摊。')}</p>
    <p>${t('Meet Ana', '和小林约')} <button type="button" data-icon="calendar" data-label="${t('Add to Calendar', '添加到日历')}" data-says="${t('The app opens a new event in Calendar, date and time filled in.', 'App 会在「日历」里新建日程，日期和时间都已填好。')}">${t('Friday at 1 pm', '周五下午一点')}</button>${t('. She arrives on', '，她坐')} <button type="button" data-icon="plane" data-label="${t('Flight UA 857', '查航班 MU5137')}" data-says="${t('The app opens the status of this flight.', 'App 会打开这趟航班的动态。')}">${t('UA 857', 'MU5137')}</button>${t('.', '过来。')}</p>
    <p>${t('One bag, up to', '行李最多')} <button type="button">${t('23 kg', '50 lb')}</button>${t('.', '。')}</p>
    <p>${t('Button color is', '按钮颜色用')} <button type="button">#1F6FF5</button>${t(', not the old one.', '，不是旧的那个。')}</p>
    <p>${t('Server went down at', '服务器宕机时间')} <button type="button">1766412000</button>${t('. Backup job runs', '，备份任务')} <button type="button">30 2 * * 1-5</button>${t('.', '。')}</p>
    <p>${t('Config from Mia', 'Mia 发来的配置')} <button type="button">{"plan":"pro","seats":4}</button></p>
    <p>${t('And whatever this is:', '还有这一串不知道是什么：')} <button type="button">cGxlYXNlIGJyaW5nIGNha2U=</button></p>
  </div>
</section>

<section class="brush">
  <div class="section-head">
    <h2>${t(raw('Can’t select it?<br><span class="brushed">Draw on it.</span>'), raw('选不中？<wbr>那就<span class="brushed">画一笔</span>。'))}</h2>
    <p>${t('Highlight words to lift them out of a video, an image or a locked PDF. Circle an area to keep it as a screenshot. One brush does both.', '涂抹文字，就能从视频、图片或禁止复制的 PDF 里取出来；圈一块区域，就能存成截图。同一支画笔搞定。')}</p>
  </div>
  <div class="desk" data-brush data-words="${JSON.stringify(demo.poster)}">
    <figure class="window poster">${lights}<img src="${ctx.asset('media/poster.webp')}" width="2000" height="1482" alt="${t('A 1938 national park poster: a volcano with a long plume of smoke, and a list of activities', '一张 1938 年的国家公园海报：冒着长烟的火山，旁边是活动列表')}" draggable="false"></figure>
    <canvas class="ink" aria-hidden="true"></canvas>
    <p class="hint">${t('Your turn: highlight a line, or circle the volcano', '换你来：涂抹一行字，或圈住火山')}</p>
    <div class="landing" aria-live="polite"></div>
    <p class="caps">${keys('⌥', 'S')}</p>
  </div>
  <p class="under"><button type="button" class="link" data-play="text">${t('Show me: highlight', '演示：涂抹')}</button><button type="button" class="link" data-play="shot">${t('Show me: circle', '演示：画圈')}</button><span class="note">${t('Poster: Lassen Volcanic National Park, WPA, 1938. Library of Congress, public domain.', '海报：拉森火山国家公园，WPA，1938 年。美国国会图书馆藏，公有领域。')}</span></p>
</section>

<section class="split redact">
  <div>
    <h2>${t(raw('<span class="covered">Cover it</span> before you share it'), raw('分享之前，<wbr>先给<span class="covered">隐私</span>打码'))}</h2>
    <p>${t('The app finds phone numbers, emails, card numbers and similar details on its own, offline. Click “3 Found · Redact”, review the marked areas, draw your own if needed, then apply. If redaction fails for any reason, the image cannot be exported.', 'App 会离线自动找出电话、邮箱、卡号等内容。点「检出 3 处 · 一键打码」，核对框选位置，需要时再补画几处，再点「应用」。只要打码出错，图片就无法导出。')}</p>
    <p class="note">${t('The app’s editor also lets you add arrows, boxes, text and step numbers.', 'App 的编辑窗口里还能加箭头、方框、文字和序号。')}</p>
  </div>
  <div class="desk" data-redact data-boxes="${JSON.stringify(demo.receipt[ctx.lang])}">${shotCard(ctx, ctx.asset(`media/receipt-${ctx.lang}.webp`))}</div>
</section>

<section class="extras">
  <h2>${t('Small jobs, done on the spot', '这些小事，顺手就办完')}</h2>
  <div>${extras(ctx).map(([kind, piece, title, text]) => html`<figure class="${kind}"><div aria-hidden="true">${piece}</div><figcaption><b>${title}</b> ${text}</figcaption></figure>`)}</div>
</section>

<section class="gallery">
  <h2>${t('Everything has its place', '各归其位')}</h2>
  <div class="wall">
    <figure>${picture(ctx, 'history', t('History window with screenshots and copied text', '历史记录窗口：截图与复制的文字'))}<figcaption><b>${t('Find it again', '随时找回')}</b> ${t('Search everything you capture, even the words inside screenshots. You choose how long history is kept.', '所有历史记录都能搜，截图里的字也能搜到。保留多久由你决定。')}</figcaption></figure>
    <figure>${picture(ctx, 'settings', t('Action bar settings with a list of actions to reorder', '动作栏设置：可拖动排序的动作列表'))}<figcaption><b>${t('Only the buttons you use', '只留你用的按钮')}</b> ${t('Drag to reorder, switch off the rest.', '拖动排序，不用的关掉。')}</figcaption></figure>
  </div>
</section>

<section class="services">
  <h2>${t('Bring the services you already use', raw('接上你已经<wbr>在用的服务'))}</h2>
  <p class="sentence">${services(ctx)}</p>
  <p class="note">${t('Change any of them. Apple Translation, Apple Vision, macOS voices and local models work offline and need no API key. Any keys you add are stored in the macOS Keychain, and requests go straight from your Mac to the service.', '每一项都能换。Apple 翻译、Apple Vision、macOS 语音和本机模型不用联网，也不用密钥。其他服务的密钥保存在 macOS 钥匙串，请求从你的 Mac 直接发往服务商。')}</p>
</section>

<section class="plugins-demo">
  <div class="split">
    <div>
      <h2>${t('Missing a button? Make one in ten lines.', raw('少一个按钮？<wbr>十行文字<wbr>就能做一个。'))}</h2>
      <p>${t('A plugin is a single text file: a link, an AI prompt or a small script. Scripts run in a sandbox and get network or file access only if the plugin requests it and you allow it.', '插件就是一个文本文件，内容可以是链接、AI 提示词或一小段脚本。脚本在沙盒中运行，只有插件声明并经你同意后，才能联网或读写文件。')}</p>
      <p class="note">${t('Prefer the Shortcuts app? Translate, Ask AI, Save to Notes App, Redact Image and Open Screen Brush are available as actions.', '习惯用「快捷指令」？翻译、问 AI、存笔记、图片打码和打开屏幕画笔都能直接调用。')}</p>
      <p class="pair"><a class="button quiet" href="${path('/plugins')}">${t('Browse plugins', '浏览插件')}</a> <a href="${path('/plugins/guide')}">${t('Have an AI make one', '让 AI 做一个')}</a></p>
      <figure class="file"><figcaption>github-search.paio</figcaption><pre><code>${PLUGIN}</code></pre></figure>
    </div>
    ${picture(ctx, 'review', t('Before a plugin is installed, the app shows what it does and its full source', '安装插件前，App 会列出它能做什么，并显示完整源代码'))}
  </div>
  <ul class="plugins">${plugins.slice(0, 6).map(p => pluginRow(ctx, p))}</ul>
</section>

<section class="split agent-demo">
  <div>
    <h2>${t('Show your coding agent what you see', raw('让编程智能体<wbr>看到你眼前的内容'))}</h2>
    <p>${t('Claude Code, Codex, Cursor and other local agents can ask for the text you just selected or an area of your screen. This feature is off by default. You circle and send each capture yourself, and secrets are redacted first.', 'Claude Code、Codex、Cursor 等本机智能体可以请求读取你刚选中的文字，或屏幕上的一块区域。这项功能默认关闭，每次截图都由你自己圈选并发送，密钥等敏感内容会先脱敏。')}</p>
  </div>
  <pre class="terminal"><code><b>${t('you', '你')}</b>    ${t('why is this dialog blank? look at my screen', '这个弹窗为什么是空的？看下我的屏幕')}
<b>agent</b>  popagent request_capture
<i>${t('PopAllInOne asks you to circle an area. You click Send.', 'PopAllInOne 请你圈选一块区域，你点「发送」。')}</i>
<b>agent</b>  ${t('The title renders but the body has zero height.', '标题渲染了，但正文高度是 0。')}
       ${t('Fixing Dialog.swift, line 48.', '正在修改 Dialog.swift 第 48 行。')}</code></pre>
</section>

<section class="faq" id="faq">
  <h2>${t('Questions', '常见问题')}</h2>
  <div>${faq.map(([q, a]) => html`<details><summary>${q}</summary><p>${a}</p></details>`)}</div>
</section>

${templates(ctx)}

<section class="final sky">
  <h2>${t(raw('<span>No account.</span> <span>No tracking.</span> <span>No cost.</span>'), '不用注册，没有追踪，也不收费。')}</h2>
  ${get(ctx)}
  <p class="note">${t('Panels on this page are recreated from the app; windows are real screenshots. Names and numbers are made up.', '本页的面板按 App 原样重建，窗口是真实截图，姓名和号码均为虚构。')} <a href="${path('/privacy')}">${t('What it does with your data', 'PopAllInOne 如何处理你的数据')}</a></p>
</section>`
  })
}

/** Install page: the three things a new user does, each with a picture of what they will see. */
export function download(ctx) {
  const { t, path, release, repo } = ctx
  return layout(ctx, {
    title: t('Install', '下载与安装'), page: 'install',
    description: t('Download PopAllInOne for Mac, drag it into Applications, allow access and select some text.', '下载 PopAllInOne，拖进「应用程序」，开启权限，然后选中一段文字。'),
    body: html`
<div class="install-head">
  <img src="${ctx.asset('icon-512.png')}" width="128" height="128" alt="">
  <h1>${t('Drag, allow, select.', '拖进去，开权限，选文字。')}</h1>
  ${get(ctx)}
</div>
<ol class="steps">
  <li>
    <div><h2>${t('Drag it into Applications', '拖进「应用程序」')}</h2>
    <p>${t('Open the downloaded file and drag the icon onto the folder. Then open PopAllInOne from Applications.', '打开下载的文件，把图标拖进文件夹，然后从「应用程序」里打开 PopAllInOne。')}</p>
    <p class="note">${t('Every release is signed and notarized, so macOS asks you to confirm only once.', '每个正式版本都经过签名和 Apple 公证，首次打开时 macOS 只会让你确认一次。')}</p></div>
    <div class="desk"><div class="dmg" role="img" aria-label="${t('The install window: the PopAllInOne icon, an arrow and the Applications folder', '安装窗口：PopAllInOne 图标、箭头和「应用程序」文件夹')}">
      <p><i></i><i></i><i></i><img src="${ctx.asset('icon-32.png')}" width="16" height="16" alt="">PopAllInOne</p>
      <img src="${ctx.asset('media/dmg.webp')}" width="1320" height="840" alt="">
      <span class="app"><img src="${ctx.asset('icon-512.png')}" width="112" height="112" alt="">PopAllInOne</span>
      <span class="folder"><svg viewBox="0 0 112 112" aria-hidden="true"><path d="M8 30a8 8 0 0 1 8-8h26l10 10h44a8 8 0 0 1 8 8v46a8 8 0 0 1-8 8H16a8 8 0 0 1-8-8z" fill="#2f86e0"/><path d="M8 44h96v42a8 8 0 0 1-8 8H16a8 8 0 0 1-8-8z" fill="#5fb0ff"/><path d="M42 82l14-28 14 28M47 73h18" fill="none" stroke="#2f86e0" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/></svg>${t('Applications', '应用程序')}</span>
    </div></div>
  </li>
  <li>
    <div><h2>${t('Let it read your selection', '允许读取选中的文字')}</h2>
    <p>${t('macOS asks before any app can read selected text. The welcome guide opens the right page in System Settings and continues automatically once you grant access.', 'macOS 要求先经你同意，App 才能读取选中的文字。欢迎引导会打开「系统设置」里的对应页面，权限开启后会自动进入下一步。')}</p>
    <p>${t('On macOS 27.3 and later, the page is called System & App Protection Override. Click +, choose PopAllInOne, then choose Override System Protections, and click OK beside each item.', 'macOS 27.3 及以上，这个页面叫「系统与App保护覆盖」：点 +，选 PopAllInOne，再选「覆盖系统保护」，逐条点「好」。')} <a href="${path('/')}#faq">${t('Why the warning?', '为什么会有警告？')}</a></p>
    <p>${t('On macOS 27.0 to 27.2, it is Device Control and Data Access, and before that Accessibility. There, you just turn on the switch.', 'macOS 27.0 到 27.2 叫「设备控制和数据访问」，更早的版本叫「辅助功能」，打开开关即可。')}</p>
    <p class="note">${t('Screen Recording is requested later, only if you use Screen Brush.', '「屏幕录制」权限稍后才会申请，只在使用屏幕画笔时需要。')}</p></div>
    <div>${picture(ctx, 'guide', t('The welcome guide, showing PopAllInOne in the System & App Protection Override list', '欢迎引导，图中「系统与App保护覆盖」列表里有 PopAllInOne'))}</div>
  </li>
  <li>
    <div><h2>${t('Select some text', '选中一段文字')}</h2>
    <p>${t('Drag across a sentence in any app and let go. The action bar appears at your pointer. The app itself stays in the menu bar.', '在任意 App 里划选一句话，松手，动作栏就出现在指针旁。App 平时待在菜单栏里。')}</p>
    <p class="note">${t('For things you cannot select, press', '遇到选不中的内容，按')} ${keys('⌥', 'S')} ${t('and draw.', '画一笔。')}</p></div>
    ${selecting(ctx)}
  </li>
</ol>
<section class="facts">
  <h2>${t('Good to know', '其他说明')}</h2>
  <dl>
    <div><dt>${t('Works on', '系统要求')}</dt><dd>${t('macOS 14 or later, Apple silicon and Intel', 'macOS 14 及以上，支持 Apple 芯片与 Intel')}</dd></div>
    <div><dt>${t('Update', '更新')}</dt><dd>${t('Once you allow automatic updates, the app checks for new versions and installs them on its own. Settings, history and permissions are kept.', '你同意自动更新后，App 会自行检查并安装新版本。设置、历史记录和权限都会保留。')} <a href="${path('/changelog')}">${t('What’s new', '更新内容')}</a></dd></div>
    <div><dt>${t('Remove', '卸载')}</dt><dd>${t('Quit it from Settings, then move it to the Trash. Settings and history are in', '在设置里退出，再把 App 移到废纸篓。设置和历史记录保存在')} <code>~/Library/Application Support/PopAllInOne</code></dd></div>
    ${release?.sha256 && html`<div><dt>SHA-256</dt><dd><code>${release.sha256}</code></dd></div>`}
    <div><dt>${t('Build it yourself', '自己编译')}</dt><dd>${t('You need Xcode.', '需要安装 Xcode。')}<pre><code>git clone https://github.com/${repo}
cd popallinone
./Scripts/bundle_app.sh</code></pre></dd></div>
  </dl>
</section>
${templates(ctx)}`
  })
}
