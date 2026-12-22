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

const button = (name, label, act) => html`<button type="button" data-act="${act}" aria-label="${label}" title="${label}">${icon(name, 17)}</button>`

export function home(ctx, plugins) {
  const { t, path, release, repo } = ctx
  const download = html`<div class="get">
    <a class="button large" href="${release?.url ?? `https://github.com/${repo}`}">${icon(release ? 'download' : 'code', 18)}${release ? t('Download for Mac', '下载 Mac 版') : t('Get the source', '获取源代码')}</a>
    <p class="note">${release ? html`${release.version} · ${(release.bytes / 1e6).toFixed(0)} MB · ${t('macOS 14 or later', 'macOS 14 及以上')}<br><a href="https://github.com/${repo}">${t('Source on GitHub', '在 GitHub 查看源代码')}</a>` : html`${t('The first signed download is on its way.', '首个签名安装包即将发布。')}<br>${t('macOS 14 or later', 'macOS 14 及以上')}`}</p>
  </div>`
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
    ${download}
  </div>
</section>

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

<section class="brush-demo">
  <div class="brush-head">
    <h2>${t('Can’t select it? Draw on it.', '选不中？那就画一笔。')}</h2>
    <p>${t('Highlight words to lift them out of a video, an image or a locked PDF. Circle an area to keep it as a screenshot. One brush does both.', '涂抹文字，就能从视频、图片或加密 PDF 里取出来；圈一块区域，就能留下截图。同一支画笔搞定。')} ${keys('⌥', 'S')}</p>
  </div>
  <div class="stage" data-brush>
    <div class="screen">${scene(ctx)}<canvas aria-hidden="true"></canvas></div>
    <div class="results" aria-live="polite" data-results><p class="hint">${t('Draw on the video. Highlight a line, or circle the diagram.', '在视频画面上画一笔：涂抹一行字，或圈住示意图。')}</p></div>
    <p class="stage-actions"><button type="button" class="link" data-play="text">${t('Show me: highlight', '演示：涂抹')}</button><button type="button" class="link" data-play="shot">${t('Show me: circle', '演示：画圈')}</button></p>
  </div>
</section>

<section class="split redact-demo">
  <div class="receipt" data-redact>
    <dl><dt>${t('Order', '订单')}</dt><dd>#20418</dd><dt>${t('Ship to', '收货人')}</dt><dd>Mia Torres</dd><dt>${t('Phone', '电话')}</dt><dd><mark>+1 (415) 555-0134</mark></dd><dt>${t('Email', '邮箱')}</dt><dd><mark>mia@example.com</mark></dd><dt>${t('Card', '银行卡')}</dt><dd><mark>4242 4242 4242 4242</mark></dd></dl>
    <button type="button" class="button small" data-redact-go aria-pressed="false">${icon('shield-check', 16)}<span data-off="${t('3 found · Redact', '检出 3 处 · 一键打码')}" data-on="${t('Undo', '撤销')}">${t('3 found · Redact', '检出 3 处 · 一键打码')}</span></button>
  </div>
  <div>
    <h2>${t('Cover the private parts before you share', '分享之前，先盖住隐私')}</h2>
    <p>${t('Screenshots stay on screen as cards you can mark up, pin or drag into another app. One click finds phone numbers, emails, card numbers and the like and blacks them out, offline. If covering fails for any reason, the image cannot be exported.', '截图会以卡片留在屏幕上，可以标注、钉住，或直接拖进其他 App。一键找出电话、邮箱、卡号等内容并涂黑，全程离线。只要遮盖出错，图片就无法导出。')}</p>
  </div>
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
    <figure class="file"><figcaption>github-search.paio</figcaption><pre><code>${PLUGIN}</code></pre></figure>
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

<section class="final" id="download">
  <img src="${ctx.asset('icon-512.png')}" alt="" width="112" height="112" loading="lazy">
  <h2>${t('No account. No tracking. No price.', '不用注册，没有追踪，也不收费。')}</h2>
  ${download}
  <p><a href="${path('/privacy')}">${t('What it does with your data', '它如何处理你的数据')}</a></p>
</section>`
  })
}
