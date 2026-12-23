// The home page. Its demos are real: the bar, the note and the brush are driven by public/site.js.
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

/** A paused lecture video: text a mouse cannot select. Positions are read from the SVG itself, so the brush is exact. */
const scene = ctx => {
  const { t } = ctx
  return raw(`<svg class="scene" viewBox="0 0 640 400" role="img" aria-label="${t('A paused lecture video about why the sky is blue', '一段暂停的课程视频，讲天空为什么是蓝色')}" xmlns="http://www.w3.org/2000/svg" font-family="system-ui, 'PingFang SC', 'Segoe UI', sans-serif">
<rect width="640" height="400" fill="#14181f"/>
<rect x="28" y="24" width="584" height="318" rx="4" fill="#f7f5ee"/>
<text x="56" y="76" font-size="25" font-weight="700" fill="#1b2430">${t('Why is the sky blue?', '天空为什么是蓝色的？')}</text>
<g font-size="17" fill="#36414f">
<text x="56" y="124">${t('Air scatters short waves more than long ones.', '空气对短波的散射远强于长波。')}</text>
<text x="56" y="156">${t('Blue light is scattered about 5 times as much as red.', '蓝光的散射强度约为红光的 5 倍。')}</text>
<text x="56" y="188">${t('So blue reaches your eyes from every direction.', '所以蓝光从四面八方进入眼睛。')}</text>
</g>
<g transform="translate(56 214)">
<rect width="300" height="100" rx="4" fill="#dfe9f7"/>
<circle cx="44" cy="50" r="20" fill="#ffc83d"/>
<g stroke-width="2.5" fill="none"><path d="M70 40L168 40L205 16M168 40L212 48" stroke="#2f6fe4"/><path d="M70 60L282 60" stroke="#dd5144"/></g>
<text x="222" y="30" font-size="13" fill="#2f6fe4">450 nm</text><text x="236" y="80" font-size="13" fill="#dd5144">700 nm</text>
</g>
<text x="380" y="252" font-size="15" font-style="italic" fill="#6a7481">I ∝ 1 / λ⁴</text>
<text x="380" y="280" font-size="13" fill="#6a7481">${t('Rayleigh, 1871', '瑞利，1871 年')}</text>
<g fill="#e9edf3"><path d="M30 362L30 382L46 372Z"/><rect x="60" y="370" width="500" height="4" rx="2" fill="#4a5361"/><rect x="60" y="370" width="188" height="4" rx="2"/><circle cx="248" cy="372" r="6"/><text x="574" y="377" font-size="12">12:47</text></g>
</svg>`)
}

/** A muted loop that plays while it is on screen, with a pause button. See public/site.js. */
const film = (ctx, name, label) => html`<figure class="film ${name}">
  <video muted loop playsinline preload="none" width="1920" height="1200" poster="${ctx.asset(`media/${name}-${ctx.lang}.webp`)}" src="${ctx.asset(`media/${name}-${ctx.lang}.mp4`)}" aria-label="${label}"></video>
  <button type="button" data-film aria-label="${ctx.t('Play video', '播放视频')}" data-play="${ctx.t('Play video', '播放视频')}" data-pause="${ctx.t('Pause video', '暂停视频')}">${icon('play', 18)}${icon('pause', 18)}</button>
</figure>`
const picture = (ctx, name, width, height, alt) => html`<img src="${ctx.asset(`media/${name}-${ctx.lang}.webp`)}" width="${width}" height="${height}" alt="${alt}" loading="lazy">`

/** The main button. Until the first release there is nothing to download, and it says so. */
const get = ctx => {
  const { t, release, repo, path } = ctx
  return html`<div class="get">
    <a class="button large" href="${release?.url ?? `https://github.com/${repo}`}">${icon(release ? 'download' : 'code', 18)}${release ? t('Download for Mac', '下载 Mac 版') : t('Get the source', '获取源代码')}</a>
    <p class="note">${release ? html`${release.version} · ${(release.bytes / 1e6).toFixed(0)} MB · ` : html`${t('The first signed download is on its way.', '首个签名安装包即将发布。')}<br>`}${t('macOS 14 or later', 'macOS 14 及以上')}${ctx.pathname === '/download' ? '' : html`<br><a href="${path('/download')}">${t('How to install', '查看安装步骤')}</a>`}</p>
  </div>`
}

const button = (name, label, act) => html`<button type="button" data-act="${act}" aria-label="${label}" title="${label}">${icon(name, 17)}</button>`

export function home(ctx, plugins) {
  const { t, path } = ctx
  const services = [
    [t('Translate', '翻译'), t('Google Translate, DeepL, your AI provider, any HTTP service', 'Google 翻译、DeepL、你的 AI 服务、任意 HTTP 接口')],
    [t('Ask AI', '问 AI'), t('ChatGPT and Claude apps, Claude Code, Codex, OpenAI-compatible APIs, Anthropic, Gemini, Ollama on your Mac', 'ChatGPT 与 Claude 客户端、Claude Code、Codex、OpenAI 兼容接口、Anthropic、Gemini、本机 Ollama')],
    [t('Search', '搜索'), t('Any search page, plus Brave, Tavily, Exa, Serper, Firecrawl or SearXNG shown in place', '任意搜索网页，也可用 Brave、Tavily、Exa、Serper、Firecrawl 或 SearXNG 直接显示结果')],
    [t('Read text', '提取文字'), t('Apple Vision offline, vision models, Baidu OCR, Tesseract, PaddleOCR', 'Apple Vision 离线识别、视觉大模型、百度 OCR、Tesseract、PaddleOCR')],
    [t('Speak', '朗读'), t('macOS voices, OpenAI-compatible speech', 'macOS 系统语音、OpenAI 兼容语音')],
    [t('Save a note', '记笔记'), t('Apple Notes, Obsidian, Notion, Logseq, Bear, Markdown files', 'Apple 备忘录、Obsidian、Notion、Logseq、Bear、Markdown 文件')]
  ]
  const faq = [
    [t('Is it really free?', '真的免费吗？'), t('Yes. There is no paid version, and the source is public under GPL-3.0. Online services you connect, such as DeepL or an AI provider, bill you directly.', '是的。没有付费版，源代码以 GPL-3.0 公开。你自己接入的在线服务（如 DeepL 或 AI 服务）由服务商直接向你收费。')],
    [t('Why does it need Accessibility and Screen Recording access?', '为什么需要「辅助功能」和「屏幕录制」权限？'), t('Accessibility lets it read the text you select and put a replacement back. Screen Recording is used only by Screen Brush and screenshots. You can use the app with just the first one.', '「辅助功能」用来读取选中的文字，并把替换结果写回去。「屏幕录制」只用于屏幕画笔和截图。只开启前者也能使用。')],
    [t('Can I use it without AI?', '不用 AI 可以吗？'), t('Yes. Copying, text transforms, content recognition, text extraction and screenshots all work offline.', '可以。复制、文本变换、内容识别、提取文字和截图都能离线使用。')],
    [t('How do I keep it from popping up in one app?', '怎么让它在某个 App 里不弹出？'), t('Open the ••• menu on the bar and turn it off for that app. You can also show the bar only when you press ⌥⌘P.', '在动作栏的 ••• 菜单里对该 App 关闭即可。也可以改成只在按下 ⌥⌘P 时显示。')],
    [t('How do I update it?', '怎么更新？'), t('Download the new version and replace the app. Your settings, history and permissions stay.', '下载新版本并替换原来的 App 即可，设置、历史记录和权限都会保留。')]
  ]
  return layout(ctx, {
    title: t('PopAllInOne: select text on your Mac and act on it', 'PopAllInOne：在 Mac 上选中文字，下一步就弹出来'), page: 'home',
    description: t('A free, open-source Mac app. Select text or draw one stroke on screen, and copy, translate, search, AI, notes and plugins appear at your pointer.', '免费开源的 Mac App。选中文字或在屏幕上画一笔，复制、翻译、搜索、AI、笔记和插件就出现在指针旁。'),
    body: html`
<section class="hero">
  <div class="hero-bar" data-hero-bar>
    <div class="bar" role="toolbar" aria-label="${t('Action bar demo', '动作栏演示')}">
      ${button('copy', t('Copy', '复制'), 'copy')}${button('languages', t('Translate', '翻译'), 'translate')}${button('search', t('Search', '搜索'), 'search')}${button('sparkles', t('Ask AI', '问 AI'), 'ai')}${button('volume-2', t('Read aloud', '朗读'), 'speak')}${button('case-sensitive', t('Transform text', '文本变换'), 'transform')}
    </div>
    <p class="scribble" aria-hidden="true">${t('this one works, click it', '这个能用，点点看')}</p>
  </div>
  <h1><span class="picked" data-hero-text>${t('Select text anywhere.', '选中任意文字，')}</span> <span class="then">${t('The next step pops up.', '下一步就弹出来。')}</span></h1>
  <div class="hero-foot">
    <p class="lead">${t('PopAllInOne puts copy, translate, search, AI, notes and your own plugins beside the pointer in every Mac app. Select anything on this page to try it.', '在任何 Mac App 里选中文字，复制、翻译、搜索、AI、笔记和你自己的插件就出现在指针旁。在这个页面上随便选一段文字试试。')}</p>
    ${get(ctx)}
  </div>
</section>

<section class="bleed opening">${film(ctx, 'select', t('A sentence in a Japanese email is selected, the bar appears, and the translation is written out. Then a sum is selected and the bar shows 800.', '选中英文邮件里的一句话，动作栏弹出，译文逐字写出；接着选中一个算式，动作栏直接显示 800。'))}</section>

<section class="split note-demo">
  <div>
    <h2>${t('It knows what you selected', raw('它看得懂<wbr>你选的是什么'))}</h2>
    <p>${t('Click a marked item. The answer sits at the end of the bar, worked out on your Mac without a network.', '点一下带标记的内容，答案就在动作栏末尾，全部在本机算出，不需要联网。')}</p>
    <p class="note">${t('Links, email, phone numbers, file paths, colors, math, timestamps, JSON, JWT, Base64, URL encoding, cron schedules and code.', '链接、邮箱、电话、文件路径、颜色、算式、时间戳、JSON、JWT、Base64、URL 编码、Cron 表达式和代码。')}</p>
  </div>
  <div class="paper" data-note>
    <p>${t('Launch dinner is', '庆功宴一共')} <button type="button">3 * 248 + 56</button>${t(', split four ways.', '，四个人平摊。')}</p>
    <p>${t('Button color is', '按钮颜色用')} <button type="button">#1F6FF5</button>${t(', not the old one.', '，不是旧的那个。')}</p>
    <p>${t('Server went down at', '服务器宕机时间')} <button type="button">1766412000</button>${t('. Backup job runs', '，备份任务')} <button type="button">30 2 * * 1-5</button>${t('.', '。')}</p>
    <p>${t('Config from Mia', 'Mia 发来的配置')} <button type="button">{"plan":"pro","seats":4}</button></p>
    <p>${t('And whatever this is:', '还有这一串不知道是什么：')} <button type="button">cGxlYXNlIGJyaW5nIGNha2U=</button></p>
  </div>
</section>

<section class="bleed chapter yellow">
  <div class="chapter-head">
    <h2>${t('Can’t select it? Draw on it.', '选不中？那就画一笔。')}</h2>
    <p>${t('Highlight words to lift them out of a video, an image or a locked PDF. Circle an area to keep it as a screenshot. One brush does both.', '涂抹文字，就能从视频、图片或加密 PDF 里取出来；圈一块区域，就能留下截图。同一支画笔搞定。')} ${keys('⌥', 'S')}</p>
  </div>
  ${film(ctx, 'brush', t('On a paused lecture, one line is highlighted and its text appears in a card. Then the diagram is circled and becomes a screenshot card.', '在暂停的课程视频上涂抹一行字，文字出现在卡片里；再圈住示意图，变成一张截图卡片。'))}
  <div class="chapter-body">
  <h3>${t('Your turn', '换你来画')}</h3>
  <div class="stage" data-brush>
    <div class="screen">${scene(ctx)}<canvas aria-hidden="true"></canvas></div>
    <div class="results" aria-live="polite" data-results><p class="hint">${t('Draw on the video. Highlight a line, or circle the diagram.', '在视频画面上画一笔：涂抹一行字，或圈住示意图。')}</p></div>
    <p class="stage-actions"><button type="button" class="link" data-play="text">${t('Show me: highlight', '演示：涂抹')}</button><button type="button" class="link" data-play="shot">${t('Show me: circle', '演示：画圈')}</button></p>
  </div>
  </div>
</section>

<section class="bleed chapter black">
  <div class="chapter-head">
    <h2>${t('Cover it before you share it', '分享之前，先盖住隐私')}</h2>
    <p>${t('One click finds phone numbers, emails, card numbers and the like and blacks them out, offline. Then drag the picture into any app. If covering fails for any reason, the image cannot be exported.', '一键找出电话、邮箱、卡号等内容并涂黑，全程离线，然后直接把图拖进其他 App。只要遮盖出错，图片就无法导出。')}</p>
  </div>
  ${film(ctx, 'redact', t('A screenshot of an order shows three private items. One click blacks them out, then the picture is dragged into a chat.', '一张订单截图里检出三处隐私，点一下全部涂黑，再把图片拖进聊天窗口。'))}
</section>

<section class="gallery">
  <h2>${t('Answers come to you', '答案直接送到眼前')}</h2>
  <div class="wall">
    <figure class="sky w7"><div>${picture(ctx, 'translate', 920, 460, t('Translation card with the original, the translation and a copy button', '翻译卡片：原文、译文和复制按钮'))}</div><figcaption><b>${t('Translate in place', '就地翻译')}</b> ${t('Pin it, compare two services, or translate it back to check.', '可以钉住、对比两家服务，或回译核对。')}</figcaption></figure>
    <figure class="night w5"><div>${picture(ctx, 'ai', 1040, 488, t('An answer from Claude Code in a floating card', '悬浮卡片里 Claude Code 的回答'))}</div><figcaption><b>${t('Ask the AI you already pay for', '用你已有的 AI')}</b> ${t('Answers stream into a card beside your text.', '回答在原文旁边逐字出现。')}</figcaption></figure>
    <figure class="mist w7 low"><div>${picture(ctx, 'history', 1680, 1080, t('History window with screenshots and copied text', '历史记录窗口：截图与取出的文字'))}</div><figcaption><b>${t('Find it again', '随时找回')}</b> ${t('Search every capture, even the words inside screenshots. You choose how long it is kept.', '搜索每次取到的内容，截图里的字也能搜到。保留多久由你决定。')}</figcaption></figure>
    <figure class="lemon w5 low"><div>${picture(ctx, 'settings', 1472, 1056, t('Action bar settings with a list of actions to reorder', '动作栏设置：可拖动排序的动作列表'))}</div><figcaption><b>${t('Only the buttons you use', '只留你用的按钮')}</b> ${t('Drag to reorder, switch off the rest.', '拖动排序，不用的关掉。')}</figcaption></figure>
  </div>
  <p class="note">${t('Every panel on this page is drawn by the app itself. The scenes around them are staged, with made-up names and numbers.', '本页所有面板都由 App 本身绘制；周围的场景是搭建的，姓名和号码均为虚构。')}</p>
</section>

<section class="services">
  <h2>${t('Bring the services you already use', '接上你已经在用的服务')}</h2>
  <dl>${services.map(([k, v]) => html`<div><dt>${k}</dt><dd>${v}</dd></div>`)}</dl>
  <p class="note">${t('API keys are kept in the macOS Keychain. Requests go straight from your Mac to the service.', 'API 密钥保存在 macOS 钥匙串，请求从你的 Mac 直接发往服务商。')}</p>
</section>

<section class="plugins-demo">
  <div class="split">
    <div>
      <h2>${t('Missing a button? Ten lines of text make one.', raw('少一个按钮？<wbr>十行文字<wbr>就能做一个。'))}</h2>
      <p>${t('A plugin is a single text file: a link, an AI prompt or a small script. Scripts run in a sandbox and get network or file access only if the file asks and you agree.', '插件就是一个文本文件，内容可以是链接、AI 提示词或一小段脚本。脚本在沙盒中运行，只有文件里声明并经你同意，才能联网或读写文件。')}</p>
      <p class="pair"><a class="button quiet" href="${path('/plugins')}">${t('Browse plugins', '浏览插件')}</a> <a href="${path('/plugins/guide')}">${t('Write your own', '自己写一个')}</a></p>
    </div>
    <div class="plugin-shot"><figure class="file"><figcaption>github-search.paio</figcaption><pre><code>${PLUGIN}</code></pre></figure>
    ${picture(ctx, 'review', 1120, 1240, t('Before a plugin is installed, the app shows what it does and its full source', '安装插件前，App 会列出它能做什么，并显示完整源码'))}</div>
  </div>
  <ul class="plugins">${plugins.slice(0, 6).map(p => pluginRow(ctx, p))}</ul>
</section>

<section class="split agent-demo">
  <div>
    <h2>${t('Show your coding agent what you see', raw('让编程智能体<wbr>看到你眼前的内容'))}</h2>
    <p>${t('Claude Code, Codex, Cursor and other local agents can ask for the text you just selected or an area of your screen. It is off until you turn it on, you circle and send each capture yourself, and secrets are redacted first.', 'Claude Code、Codex、Cursor 等本机智能体可以请求你刚选中的文字或屏幕上的一块区域。默认关闭；每次截图都由你亲手圈选并点击发送，密钥等敏感内容会先脱敏。')}</p>
  </div>
  <pre class="terminal"><code><b>${t('you', '你')}</b>    ${t('why is this dialog blank? look at my screen', '这个弹窗为什么是空的？看下我的屏幕')}
<b>agent</b>  popagent request_capture
<i>${t('PopAllInOne asks you to circle an area. You press Send.', 'PopAllInOne 请你圈选一块区域，你点击「发送」。')}</i>
<b>agent</b>  ${t('The title renders but the body has zero height.', '标题渲染了，但正文高度是 0。')}
       ${t('Fixing Dialog.swift, line 48.', '正在修改 Dialog.swift 第 48 行。')}</code></pre>
</section>

<section class="faq">
  <h2>${t('Questions', '常见问题')}</h2>
  <div>${faq.map(([q, a]) => html`<details><summary>${q}</summary><p>${a}</p></details>`)}</div>
</section>

<section class="bleed final">
  <h2>${t('No account. No tracking. No price.', '不用注册，没有追踪，也不收费。')}</h2>
  ${get(ctx)}
  <p><a href="${path('/privacy')}">${t('What it does with your data', '它如何处理你的数据')}</a></p>
</section>`
  })
}

/** Install page: the three things a new user does, each with a picture of what they will see. */
export function download(ctx) {
  const { t, path, release, repo } = ctx
  return layout(ctx, {
    title: t('Install', '下载与安装'), page: 'install',
    description: t('Download PopAllInOne for Mac, drag it into Applications, turn on Accessibility and select some text.', '下载 PopAllInOne，拖进「应用程序」，开启「辅助功能」，然后选中一段文字。'),
    body: html`
<div class="install-head">
  <h1>${t('Drag, allow, select.', '拖进去，点允许，选文字。')}</h1>
  ${get(ctx)}
</div>
<ol class="steps">
  <li>
    <div><h2>${t('Drag it into Applications', '拖进「应用程序」')}</h2>
    <p>${t('Open the downloaded file and drag the icon onto the folder. Then open PopAllInOne from Applications.', '打开下载的文件，把图标拖到文件夹上，然后从「应用程序」里打开 PopAllInOne。')}</p>
    <p class="note">${t('Every release is signed and notarized, so macOS asks you to confirm only once.', '每个正式版本都经过签名和 Apple 公证，首次打开时 macOS 只需确认一次。')}</p></div>
    <div class="slab"><div class="dmg" role="img" aria-label="${t('The install window: the PopAllInOne icon, an arrow and the Applications folder', '安装窗口：PopAllInOne 图标、箭头和「应用程序」文件夹')}">
      <p><i></i><i></i><i></i>PopAllInOne</p>
      <img src="${ctx.asset('media/dmg.webp')}" width="1320" height="840" alt="">
      <span class="app"><img src="${ctx.asset('icon-512.png')}" width="112" height="112" alt="">PopAllInOne</span>
      <span class="folder"><svg viewBox="0 0 112 112" aria-hidden="true"><path d="M8 30a8 8 0 0 1 8-8h26l10 10h44a8 8 0 0 1 8 8v46a8 8 0 0 1-8 8H16a8 8 0 0 1-8-8z" fill="#2f86e0"/><path d="M8 44h96v42a8 8 0 0 1-8 8H16a8 8 0 0 1-8-8z" fill="#5fb0ff"/><path d="M42 82l14-28 14 28M47 73h18" fill="none" stroke="#2f86e0" stroke-width="5" stroke-linecap="round" stroke-linejoin="round"/></svg>${t('Applications', '应用程序')}</span>
    </div></div>
  </li>
  <li>
    <div><h2>${t('Turn on Accessibility', '开启「辅助功能」')}</h2>
    <p>${t('macOS asks before any app may read selected text. The welcome guide opens the right page in System Settings and moves on by itself once the switch is on.', 'macOS 要求你先同意，App 才能读取选中的文字。欢迎引导会打开「系统设置」里对应的页面，开关一打开就自动进入下一步。')}</p>
    <p class="note">${t('Screen Recording is asked for later, only if you use Screen Brush.', '「屏幕录制」稍后才会询问，只有使用屏幕画笔时才需要。')}</p></div>
    <div class="slab plain">${picture(ctx, 'guide', 1760, 1120, t('The welcome guide, showing PopAllInOne switched on in the Accessibility list', '欢迎引导，图中「辅助功能」列表里的 PopAllInOne 已打开'))}</div>
  </li>
  <li>
    <div><h2>${t('Select something', '选中一段文字')}</h2>
    <p>${t('Drag across a sentence in any app and let go. The bar appears at your pointer. The app itself stays in the menu bar.', '在任何 App 里划过一句话，松手，动作栏就出现在指针旁。App 本身待在菜单栏里。')}</p>
    <p class="note">${t('For things you cannot select, press', '遇到选不中的内容，按')} ${keys('⌥', 'S')} ${t('and draw.', '画一笔。')}</p></div>
    <div class="slab plain">${film(ctx, 'select', t('A sentence is selected, the bar appears, and the translation is written out.', '选中一句话，动作栏弹出，译文逐字写出。'))}</div>
  </li>
</ol>
<section class="facts">
  <h2>${t('Good to know', '其他说明')}</h2>
  <dl>
    <div><dt>${t('Works on', '系统要求')}</dt><dd>${t('macOS 14 or later, Apple silicon and Intel', 'macOS 14 及以上，支持 Apple 芯片与 Intel')}</dd></div>
    <div><dt>${t('Update', '更新')}</dt><dd>${t('Download the new version and drag it in again. Settings, history and permissions stay.', '下载新版本，再拖一次替换即可。设置、历史记录和权限都会保留。')} <a href="${path('/changelog')}">${t('What’s new', '更新内容')}</a></dd></div>
    <div><dt>${t('Remove', '卸载')}</dt><dd>${t('Quit it from Settings, then move it to the Trash. Settings and history are in', '在设置里退出，再移到废纸篓。设置和历史记录保存在')} <code>~/Library/Application Support/PopAllInOne</code></dd></div>
    ${release?.sha256 && html`<div><dt>SHA-256</dt><dd><code>${release.sha256}</code></dd></div>`}
    <div><dt>${t('Build it yourself', '自己编译')}</dt><dd>${t('You need Xcode.', '需要安装 Xcode。')}<pre><code>git clone https://github.com/${repo}
cd popallinone
./Scripts/bundle_app.sh</code></pre></dd></div>
  </dl>
</section>`
  })
}
