// Page templates. Everything interpolated by `html` is escaped.
import { readFileSync, existsSync } from 'node:fs'
import { html, raw, icon, pluginIcon, safeURL, markdown, esc } from './html.js'

// In the image these sit next to the server; in a checkout they are read from the repository.
const doc = (name, path) => {
  const local = new URL(`docs/${name}`, import.meta.url)
  return readFileSync(existsSync(local) ? local : new URL(`../${path}`, import.meta.url), 'utf8')
}
/** The plugin guide as written. The app has the same files inside, for the AI instructions it copies. */
export const guideSource = {
  en: doc('PluginGuide.md', 'macos/Sources/PopAllInOneCore/Plugins/PluginGuide.md'),
  zh: doc('PluginGuide.zh-Hans.md', 'macos/Sources/PopAllInOneCore/Plugins/PluginGuide.zh-Hans.md')
}
const guides = { en: markdown(guideSource.en), zh: markdown(guideSource.zh) }
const changes = { en: markdown(doc('CHANGELOG.md', 'CHANGELOG.md')), zh: markdown(doc('CHANGELOG.zh-CN.md', 'CHANGELOG.zh-CN.md')) }

const day = (ctx, ms) => html`<time datetime="${new Date(ms).toISOString()}">${new Intl.DateTimeFormat(ctx.lang === 'zh' ? 'zh-CN' : 'en-US', { year: 'numeric', month: 'short', day: 'numeric', timeZone: 'UTC' }).format(ms)}</time>`
const moment = ms => new Date(ms).toISOString().slice(0, 16).replace('T', ' ')

export const wordmark = html`<span class="wordmark" aria-label="PopAllInOne"><b>Pop</b> All <i>in</i> One</span>`

export function layout(ctx, { title, description = '', body, page = '', index = true, script = 'site.js', source }) {
  const { t, path, pathname, user } = ctx
  const full = pathname === '/' ? title : `${title} · PopAllInOne`
  const link = (href, label) => html`<a href="${path(href)}"${pathname === href || (href === '/plugins' && pathname.startsWith('/plugins/') && pathname !== '/plugins/guide') ? raw(' aria-current="page"') : ''}>${label}</a>`
  return html`<html lang="${ctx.lang === 'zh' ? 'zh-Hans' : 'en'}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${full}</title>
<meta name="description" content="${description}">
${index ? '' : html`<meta name="robots" content="noindex">`}
<link rel="canonical" href="${ctx.origin}${path(pathname)}">
<link rel="alternate" hreflang="en" href="${ctx.origin}${path(pathname, 'en')}">
<link rel="alternate" hreflang="zh-Hans" href="${ctx.origin}${path(pathname, 'zh')}">
<link rel="alternate" hreflang="x-default" href="${ctx.origin}${path(pathname, 'en')}">
${source && html`<link rel="alternate" type="text/markdown" href="${ctx.origin}${path(source)}">`}
<link rel="alternate" type="application/atom+xml" title="PopAllInOne plugins" href="${path('/plugins/feed.xml')}">
<meta property="og:title" content="${full}">
<meta property="og:description" content="${description}">
<meta property="og:type" content="website">
<meta property="og:url" content="${ctx.origin}${path(pathname)}">
<meta property="og:image" content="${ctx.origin}${ctx.asset('og.png')}">
<meta name="twitter:card" content="summary_large_image">
<meta name="theme-color" content="#F3F4F7" media="(prefers-color-scheme: light)">
<meta name="theme-color" content="#151619" media="(prefers-color-scheme: dark)">
<link rel="icon" href="${ctx.asset('icon-32.png')}" sizes="32x32">
<link rel="apple-touch-icon" href="${ctx.asset('icon-180.png')}">
<link rel="preload" href="${ctx.asset('fonts/PlusJakartaSans.woff2')}" as="font" type="font/woff2" crossorigin>
<link rel="stylesheet" href="${ctx.asset('site.css')}">
<script src="${ctx.asset(script)}" type="module"></script>
</head>
<body class="${page}">
<a class="skip" href="#main">${t('Skip to content', '跳到正文')}</a>
<header class="top">
  <a class="brand" href="${path('/')}"><img src="${ctx.asset('icon-180.png')}" alt="" width="28" height="28">${wordmark}</a>
  <nav aria-label="${t('Main', '主导航')}">
    ${link('/download', t('Install', '安装'))}
    ${link('/plugins', t('Plugins', '插件'))}
    ${link('/plugins/guide', t('Docs', '开发文档'))}
    ${link('/changelog', t('Changelog', '更新日志'))}
    <a href="https://github.com/${ctx.repo}">GitHub</a>
    <a href="${path(pathname, ctx.lang === 'zh' ? 'en' : 'zh')}" hreflang="${ctx.lang === 'zh' ? 'en' : 'zh-Hans'}" lang="${ctx.lang === 'zh' ? 'en' : 'zh-Hans'}">${ctx.lang === 'zh' ? 'English' : '中文'}</a>
    ${user?.admin && html`<a href="${path('/admin')}">${t('Review', '审核')}${ctx.pending ? html` <span class="count">${ctx.pending}</span>` : ''}</a>`}
  </nav>
</header>
<main id="main">${body}</main>
<footer class="bottom">
  <div class="bottom-main">
    <p>${wordmark}<br>${t('Free and open source under GPL-3.0.', '免费开源，GPL-3.0 协议。')}</p>
    <ul>
      <li><a href="${path('/download')}">${t('Install', '下载与安装')}</a></li>
      <li><a href="${path('/plugins')}">${t('Plugins', '插件商店')}</a></li>
      <li><a href="${path('/plugins/guide')}">${t('Plugin docs', '插件开发文档')}</a></li>
      <li><a href="${path('/changelog')}">${t('Changelog', '更新日志')}</a></li>
      <li><a href="${path('/privacy')}">${t('Privacy', '隐私')}</a></li>
      <li><a href="https://github.com/${ctx.repo}/issues">${t('Report a bug', '反馈问题')}</a></li>
      <li><a href="https://github.com/${ctx.repo}">${t('Source code', '源代码')}</a></li>
    </ul>
  </div>
  <div class="credits">
    <p>${t(html`Created by indie developer <a href="https://jovidalao.com">jovidalao</a>. Also builds <a href="https://peelday.jovidalao.com">Peelday</a> (sticker diary) and <a href="https://converloopai.com">Converloop</a> (AI language tutor).`,
      html`由独立开发者 <a href="https://jovidalao.com">jovidalao</a> 开发，另著有贴纸手帐 <a href="https://peelday.jovidalao.com/zh">Peelday</a> 与 AI 外语陪练 <a href="https://converloopai.com/zh">Converloop</a>。`)}</p>
    <p>${t(html`Special thanks to <a href="https://x.com/Kubai087">Kubai</a> for designing the PopAllInOne app icon.`,
      html`特别鸣谢 <a href="https://x.com/Kubai087">Kubai</a> 为 PopAllInOne 设计应用图标。`)}</p>
  </div>
</footer>
</body>
</html>`
}

export function message(ctx, title, text, action) {
  return layout(ctx, { title, index: false, page: 'narrow', body: html`<div class="message"><h1>${title}</h1><p>${text}</p>${action && html`<p><a class="button" href="${action.href}">${action.label}</a></p>`}</div>` })
}

// MARK: - Plugins

const permissionLabel = (ctx, p) => ({
  network: ctx.t('Network', '联网'), localhost: ctx.t('Local services', '访问本机服务'), files: ctx.t('Personal folders', '读写个人文件夹'), full: ctx.t('Full access', '完全访问'),
  ai: ctx.t('Asks your AI', '向你的 AI 提问'), links: ctx.t('Opens web pages', '打开网页'), page: ctx.t('Sees the web page address', '读取当前网页的网址')
})[p] ?? (p.startsWith('localhost:') ? ctx.t(`Local port ${p.slice(10)}`, `本机端口 ${p.slice(10)}`)
  : p.startsWith('write:') ? ctx.t(`Changes ${p.slice(6)}`, `修改 ${p.slice(6)}`) : ctx.t(`Reads ${p}`, `读取 ${p}`))
const actionLabel = (ctx, a) => ({
  open: ctx.t('Opens a link', '打开链接'), ai: ctx.t('AI prompt', 'AI 提示词'), shell: 'Shell', python: 'Python', applescript: 'AppleScript', javascript: 'JavaScript'
})[a] ?? a
/** What runs: a prompt may be answered by a program or an app on the user's Mac instead of their own AI. */
const runs = (ctx, info) => info.command ? ctx.t('Local program', '本机程序') : info.app ? ctx.t('AI app', 'AI 应用') : actionLabel(ctx, info.action)
const group = p => p.info.action === 'open' ? 'open' : p.info.action === 'ai' ? 'ai' : 'script'

/**
 * A plugin file has its words in one language. The other one for the official plugins is here, and a line icon for a
 * plugin that shows the icon of an app, which only a Mac has.
 */
const OFFICIAL = {
  'send-to-muse': { icon: 'kubai:send', en: ['Send to Muse', 'Opens the Muse app and pastes the selected text or screenshot into its input box (by way of the clipboard)'] },
  'action-items': { zh: ['提取待办事项', '让 AI 从文字或截图中列出谁要在什么时候做什么'] },
  'apple-maps': { zh: ['在 Apple 地图中打开', '在 Apple 地图中查找选中的地点或地址'] },
  'bob-translate': { icon: 'kubai:languages', en: ['Translate with Bob', 'Sends the selected text or screenshot to Bob 1.5 or later on your Mac. Bob uses your configured services and shows the translation.'] },
  'change-tone': { zh: ['调整语气', '让 AI 按指定的语气改写选中的文字'] },
  'clean-link': { zh: ['清理链接', '复制选中的链接，并去掉其中的跟踪参数'] },
  'commit-message': { zh: ['撰写提交说明', '让 AI 根据选中的 diff 写出 Git 提交说明'] },
  'csv-to-markdown': { zh: ['表格转 Markdown', '将选中的 CSV 或电子表格单元格复制为 Markdown 表格'] },
  'draft-reply': { zh: ['草拟回复', '让 AI 为选中的消息写一段简短回复'] },
  'explain-simply': { zh: ['通俗解释', '让 AI 用大白话解释选中的内容'] },
  'half-size': { zh: ['缩小一半', '生成一份宽高各减半的截图'] },
  'inspect-characters': { zh: ['查看字符编码', '列出每个选中字符的 Unicode 名称与码位'] },
  'json-minify': { zh: ['压缩 JSON', '将选中的 JSON 原位替换为紧凑的单行格式'] },
  'json-to-typescript': { zh: ['JSON 转 TypeScript', '根据选中的 JSON 示例生成 TypeScript 接口'] },
  'mdn-search': { zh: ['搜索 MDN', '在 MDN Web Docs 中查找选中的 HTML、CSS 或 JavaScript 术语'] },
  'npm-package': { zh: ['打开 npm 包', '在 npmjs.com 打开选中的包名'] },
  'open-doi': { zh: ['打开 DOI 论文', '通过 doi.org 打开选中的 DOI 对应的论文'] },
  slugify: { zh: ['生成网址别名', '将选中的标题转成小写的网址别名并复制'] },
  'sum-numbers': { zh: ['数字求和', '显示选中内容里所有数字的合计、平均值与范围'] },
  'wayback-machine': { zh: ['查看网页存档', '在互联网档案馆打开选中链接的最新存档'] }
}
const about = (ctx, { id, info, official }) => {
  const other = (official && OFFICIAL[id]) || {}, [name, description] = other[ctx.lang] ?? [info.name, info.description]
  return { ...info, name, description, icon: other.icon ?? info.icon }
}
/** What `when:` may name, in the words of `PluginContentType`. */
const CONTENT = {
  text: ['Text', '文字'], image: ['Screenshots', '截图'], url: ['Links', '网址'], email: ['Email addresses', '邮箱'], phone: ['Phone numbers', '电话'], path: ['File paths', '本地文件路径'],
  color: ['Colors', '色值'], time: ['Timestamps', '时间戳'], math: ['Calculations', '算式'], urlencoded: ['URL-encoded text', 'URL 编码'], cron: ['Cron expressions', 'Cron 表达式'],
  command: ['Shell commands', '终端命令'], code: ['Code or errors', '代码或报错'], word: ['Single words', '单个词'], json: ['JSON', 'JSON'], jwt: ['JWT', 'JWT'], base64: ['Base64', 'Base64']
}

const tags = (ctx, p) => html`<ul class="tags"><li>${runs(ctx, p.info)}</li>${p.info.permissions.map(x => html`<li class="warn">${permissionLabel(ctx, x)}</li>`)}</ul>`
const by = (ctx, p) => p.official ? html`<span class="official">${icon('circle-check', 14)}${ctx.t('Official', '官方')}</span>` : html`@${p.owner}`

export function pluginRow(ctx, p) {
  const info = about(ctx, p)
  return html`<li class="plugin" data-group="${group(p)}" data-text="${[info.name, info.description, p.info.name, p.info.description, p.id, p.owner].join(' ').toLowerCase()}">
  <span class="tile">${pluginIcon(info, 22)}</span>
  <div>
    <h3><a href="${ctx.path(`/plugins/${p.id}`)}">${info.name}</a></h3>
    <p>${info.description}</p>
    <div class="meta">${by(ctx, p)}${tags(ctx, p)}</div>
  </div>
  <a class="button quiet small get-it" href="popallinone://plugin?id=${p.id}" data-install="${p.id}" aria-label="${ctx.t(`Install ${info.name}`, `安装 ${info.name}`)}">${ctx.t('Install', '安装')}</a>
</li>`
}

export function directory(ctx, plugins) {
  const { t } = ctx
  const groups = [['all', t('All', '全部')], ['open', t('Links and search', '链接与搜索')], ['ai', t('AI prompts', 'AI 提示词')], ['script', t('Scripts', '脚本')]]
  return layout(ctx, {
    title: t('Plugins', '插件商店'), page: 'store',
    description: t('Free plugins for the PopAllInOne action bar. Every one is read by a person and signed before it is listed.', 'PopAllInOne 动作栏的免费插件。每个插件都经过人工阅读源码并签名后才上架。'),
    body: html`
    <div class="store-head">
      <div>
        <h1>${t('Extend the action bar for your workflow', raw('按需扩展动作栏能力'))}</h1>
        <p class="lead">${t('Each plugin is a single readable text file. Every submission is manually reviewed and signed before listing, and verified by the app on install.', '每个插件均为单个可读文本文件。上架前经人工审核源码并签名，安装时由应用自动校验签名。')}</p>
      </div>
      <p class="store-actions"><a class="button quiet" href="${ctx.path('/plugins/submit')}">${icon('upload', 16)}${t('Submit a plugin', '投稿插件')}</a>${ctx.user && html`<a href="${ctx.path('/plugins/mine')}">${t('My plugins', '我的插件')}</a>`}</p>
    </div>
    <form class="filters" role="search" data-filters>
      <label class="search">${icon('search', 16)}<span class="hidden">${t('Search plugins', '搜索插件')}</span><input type="search" name="q" placeholder="${t('Search plugins', '搜索插件')}" autocomplete="off"></label>
      <fieldset><legend class="hidden">${t('Kind', '类型')}</legend>${groups.map(([value, label], i) => html`<label class="chip"><input type="radio" name="kind" value="${value}"${i ? '' : raw(' checked')}><span>${label}</span></label>`)}</fieldset>
    </form>
    <ul class="plugins">${plugins.map(p => pluginRow(ctx, p))}</ul>
    <p class="empty" data-empty${plugins.length ? raw(' hidden') : ''}>${plugins.length ? t('No matching plugins found. See the documentation to generate one with AI:', '未找到匹配的插件，可查阅文档由 AI 协助编写：') : t('Initial plugins are under review. Meanwhile, refer to the guide:', '首批插件正在审核中，可先查阅开发文档：')} <a href="${ctx.path('/plugins/guide')}">${t('Plugin docs', '查看开发文档')}</a></p>
    ${installHelp(ctx)}`
  })
}

const installHelp = ctx => html`<div class="toast" role="status" data-install-help hidden>
  <p>${ctx.t('Opening PopAllInOne to install…', '正在打开 PopAllInOne 安装…')}</p>
  <p>${ctx.t('Nothing happened?', '没有反应？')} <a href="${ctx.path('/')}#download">${ctx.t('Get the app', '先下载 App')}</a>${ctx.t(' or ', '，或者')}<a data-file href="/plugins">${ctx.t('download the file', '下载插件文件')}</a></p>
</div>`

const source = (text, diff) => html`<div class="code${diff ? ' diff' : ''}" tabindex="0"><ol>${(diff ?? text.split('\n').map(l => [' ', l])).map(([mark, line]) => html`<li${mark === '+' ? raw(' class="add"') : mark === '-' ? raw(' class="del"') : ''}><code>${line || ' '}</code></li>`)}</ol></div>`

/** Checker messages mark code with backticks. */
const words = (ctx, text) => ctx.pick(text).split('`').map((part, i) => i % 2 ? html`<code>${part}</code>` : part)

const abilities = (ctx, report) => html`<ul class="abilities">${report.capabilities.map(c => html`<li${c.risky ? raw(' class="risky"') : ''}>${icon(c.risky ? 'triangle-alert' : 'check', 16)}<span>${words(ctx, c)}</span></li>`)}</ul>`

export function detail(ctx, p, history) {
  const { t } = ctx, info = about(ctx, p)
  const homepage = safeURL(p.info.homepage)
  const issue = `https://github.com/${ctx.repo}/issues/new?${new URLSearchParams({ template: 'plugin_report.yml', title: `[Plugin] ${p.id}`, plugin: p.id })}`
  return layout(ctx, {
    title: info.name, description: info.description, page: 'plugin-page', index: !p.delisted_at,
    body: html`
    <p class="crumb"><a href="${ctx.path('/plugins')}">${t('Plugins', '插件商店')}</a></p>
    <div class="plugin-head">
      <span class="tile large">${pluginIcon(info, 34)}</span>
      <div><h1>${info.name}</h1><p class="lead">${info.description}</p></div>
      ${p.delisted_at ? '' : html`<p class="plugin-actions"><a class="button" href="popallinone://plugin?id=${p.id}" data-install="${p.id}">${t('Install', '安装')}</a><a href="/plugins/${p.id}.paio" download>${t('Download .paio', '下载 .paio 文件')}</a></p>`}
    </div>
    ${p.delisted_at ? html`<p class="notice bad">${t('This plugin was removed from the directory', '该插件已下架')}${t(': ', '：')}${p.delist_reason}</p>` : ''}
    <div class="plugin-body">
      <div>
        <h2>${t('Capabilities', '权限与能力')}</h2>
        <p class="note">${t('Derived directly from the source by the same checker used in the app, rather than from the description.', '由与应用一致的检查工具分析源码得出，并非取自插件简介。')}</p>
        ${abilities(ctx, p.report)}
        <h2>${t('Source', '源代码')}</h2>
        <p class="note">${t('Complete source of this plugin.', '以下为该插件的完整源代码。')}</p>
        ${source(p.source)}
      </div>
      <aside>
        <dl>
          <dt>${t('Author', '作者')}</dt><dd>${p.official ? html`${by(ctx, p)}` : html`<a href="https://github.com/${p.owner}">@${p.owner}</a>`}</dd>
          <dt>${t('Version', '版本')}</dt><dd>${p.version}</dd>
          <dt>${t('Updated', '更新时间')}</dt><dd>${day(ctx, p.updated_at)}</dd>
          <dt>${t('Works on', '适用内容')}</dt><dd>${p.info.when.map(kind => CONTENT[kind] ? t(...CONTENT[kind]) : kind).join(t(', ', '、'))}</dd>
          ${p.info.apps?.length > 0 && html`<dt>${t('Only in', '仅限 App')}</dt><dd>${p.info.apps.join(', ')}</dd>`}
          <dt>${t('Downloads', '下载次数')}</dt><dd>${p.downloads}</dd>
          ${homepage && html`<dt>${t('Website', '主页')}</dt><dd><a href="${homepage}" rel="nofollow ugc noopener">${new URL(homepage).host}</a></dd>`}
        </dl>
        <p><a href="${issue}">${t('Report this plugin', '举报这个插件')}</a></p>
        ${history.length > 1 && html`<h2>${t('Versions', '历史版本')}</h2><ul class="history">${history.map(h => html`<li><b>${h.version}</b> ${day(ctx, h.reviewed_at)}${h.author_note && html`<br>${h.author_note}`}</li>`)}</ul>`}
      </aside>
    </div>
    ${installHelp(ctx)}`
  })
}

export const reportBox = (ctx, report) => html`<div class="report ${report.ok ? 'good' : 'bad'}">
  <h3>${report.ok ? ctx.t('Ready to submit', '可以投稿') : ctx.t('Fix these first', '请先修改以下问题')}</h3>
  ${report.errors.length ? html`<ul class="abilities">${report.errors.map(e => html`<li class="risky">${icon('circle-x', 16)}<span>${words(ctx, e)}</span></li>`)}</ul>` : ''}
  ${report.ok ? abilities(ctx, report) : ''}
  ${report.cautions.length ? html`<h4>${ctx.t('A reviewer will look closely at', '审核时会重点查看')}</h4><ul class="abilities">${report.cautions.map(e => html`<li class="risky">${icon('eye', 16)}<span>${words(ctx, e)}</span></li>`)}</ul>` : ''}
</div>`

const SAMPLE = `paio 1
id: my-first-plugin
name: Search Wikipedia
description: Look up the selection on Wikipedia
author: Your Name
version: 1.0.0
icon: kubai:book-open

--- open
https://en.wikipedia.org/w/index.php?search={text}`

export function submit(ctx, { source: text = '', note = '', report } = {}) {
  const { t } = ctx
  return layout(ctx, {
    title: t('Submit a plugin', '投稿插件'), page: 'submit', script: 'submit.js',
    description: t('Check your plugin in the browser, then send it for review.', '在网页上检查你的插件，然后提交审核。'),
    body: html`
    <p class="crumb"><a href="${ctx.path('/plugins')}">${t('Plugins', '插件商店')}</a></p>
    <h1>${t('Submit a plugin', '投稿插件')}</h1>
    <p class="lead">${t('Drop in or paste a .paio file for live validation before signing in.', '拖入或粘贴 .paio 文件即可实时校验，无需登录。')} <a href="${ctx.path('/plugins/guide')}">${t('Plugin documentation', '插件开发文档')}</a></p>
    <form method="post" action="${ctx.path('/plugins/submit')}" class="submit-grid" data-submit data-lang="${ctx.lang}" data-signed-in="${ctx.user ? 'yes' : ''}">
      <div class="editor">
        <div class="editor-bar"><label class="button quiet small file">${icon('file-up', 16)}${t('Choose file', '选择文件')}<input type="file" accept=".paio,text/plain" data-file></label><button type="button" class="link" data-sample="${SAMPLE}">${t('Load example', '填入示例')}</button></div>
        <label class="hidden" for="source">${t('Plugin source', '插件源代码')}</label>
        <textarea id="source" name="source" spellcheck="false" autocapitalize="off" autocomplete="off" wrap="off" required placeholder="paio 1">${text}</textarea>
      </div>
      <div class="side">
        <div data-report aria-live="polite">${report ? reportBox(ctx, report) : html`<div class="report"><h3>${t('Automated checks', '自动校验范围')}</h3><p>${t('Validates format, version, id ownership, declared permissions, target hosts, and unsafe patterns such as downloading and executing remote code, followed by manual source review.', '校验格式、版本号、id 归属、声明权限、目标域名，以及下载并执行远程代码等风险模式；随后进入人工源码审核。')}</p></div>`}</div>
        ${ctx.user ? html`
        <label for="note">${t('Note for the reviewer (optional)', '给审核者的说明（选填）')}</label>
        <textarea id="note" name="note" rows="3" maxlength="1000" placeholder="${t('What changed, or why it needs a permission', '更新了什么，或为什么需要某项权限')}">${note}</textarea>
        <button class="button" data-send>${t('Submit for review', '提交审核')}</button>
        <p class="note">${t('Signed in as', '当前账号')} @${ctx.user.login}. ${t('By submitting, you confirm you wrote this plugin or have the right to share it, and agree it can be listed for free.', '提交即确认该插件由你编写或你有权分享，并同意免费上架。')}</p>`
        : html`<a class="button" href="/auth/login?next=${encodeURIComponent(ctx.path('/plugins/submit'))}" data-login>${icon('log-in', 18)}${t('Sign in with GitHub to submit', '用 GitHub 登录后提交')}</a>
        <p class="note">${t('We only read your public profile to show who made the plugin. Your draft stays in this tab.', '只读取你的公开资料，用于显示插件作者。草稿会保留在当前标签页。')}</p>`}
      </div>
    </form>
    <section class="rules">
      <h2>${t('Review process', '审核流程')}</h2>
      <ol>
        <li>${t('The server re-runs automated checks; submissions with validation errors do not enter the review queue.', '服务器会重新执行自动校验，存在错误的投稿不会进入审核队列。')}</li>
        <li>${t('Maintainers review the source line by line. Link and AI prompt plugins requiring no extra permissions are prioritized.', '维护者逐行审阅源码；无需额外权限的链接类与 AI 提示词类插件优先处理。')}</li>
        <li>${t('Review decisions and feedback appear under My plugins. To revise a submission, upload a new file using the same id.', '审核结论与说明会显示在「我的插件」；如需修改，使用相同 id 重新提交即可。')}</li>
        <li>${t('Approved plugins are signed and published immediately. Updates to an id are restricted to its owner.', '通过审核后将立即签名并上架；同一 id 仅限原提交者发布更新。')}</li>
      </ol>
      <h2>${t('Rejection criteria', '不予收录的情形')}</h2>
      <ul>
        <li>${t('Obfuscated or encoded logic, or scripts that download and execute remote code.', '包含混淆或编码逻辑，或下载并执行远程代码的脚本。')}</li>
        <li>${t('Excessive permissions beyond the stated function, or transmitting selected text to undisclosed destinations.', '声明超出功能所需的权限，或将所选文本发送至描述中未说明的目标地址。')}</li>
        <li>${t('Impersonating another product or duplicating an existing plugin.', '冒充其他产品或照搬现有插件。')}</li>
      </ul>
    </section>`
  })
}

const STATUS = {
  pending: ['Waiting for review', '等待审核'], approved: ['Published', '已发布'], changes: ['Changes needed', '需要修改'],
  rejected: ['Not accepted', '未通过'], withdrawn: ['Withdrawn', '已撤回']
}
const status = (ctx, s) => html`<span class="status ${s}">${ctx.t(...STATUS[s])}</span>`

export function mine(ctx, submissions, plugins) {
  const { t } = ctx
  const sent = ctx.url.searchParams.get('sent')
  return layout(ctx, {
    title: t('My plugins', '我的插件'), index: false, page: 'account',
    body: html`
    <div class="store-head"><div><h1>${t('My plugins', '我的插件')}</h1><p class="lead">@${ctx.user.login}</p></div>
      <div class="store-actions"><a class="button" href="${ctx.path('/plugins/submit')}">${t('Submit a plugin', '投稿插件')}</a>
      <form method="post" action="${ctx.path('/auth/logout')}"><button class="link">${t('Sign out', '退出登录')}</button></form></div></div>
    ${sent && submissions.some(s => String(s.id) === sent) ? html`<p class="notice good">${t('Submitted. The result will appear here.', '已提交，审核结果会显示在这里。')}</p>` : ''}
    <h2>${t('Submissions', '投稿记录')}</h2>
    ${submissions.length ? html`<ul class="rows">${submissions.map(s => html`<li>
      <span class="tile">${pluginIcon(s.info, 20)}</span>
      <div><b>${s.info.name}</b> ${s.version} ${status(ctx, s.status)}<br><span class="note">${day(ctx, s.created_at)} · ${s.plugin_id}</span>${s.review_note ? html`<p class="review-note">${s.review_note}</p>` : ''}</div>
      ${s.status === 'pending' ? html`<form method="post" action="${ctx.path(`/submissions/${s.id}/withdraw`)}"><button class="button quiet small">${t('Withdraw', '撤回')}</button></form>` : ''}
    </li>`)}</ul>` : html`<p class="empty">${t('Nothing here yet.', '还没有投稿。')}</p>`}
    ${plugins.length ? html`<h2>${t('Listed', '已上架')}</h2><ul class="rows">${plugins.map(p => html`<li>
      <span class="tile">${pluginIcon(p.info, 20)}</span>
      <div><b><a href="${ctx.path(`/plugins/${p.id}`)}">${p.info.name}</a></b> ${p.version}<br><span class="note">${p.delisted_at ? html`${t('Removed', '已下架')}${t(': ', '：')}${p.delist_reason}` : t(`${p.downloads} downloads`, `${p.downloads} 次下载`)}</span></div>
      ${p.delisted_at ? '' : html`<details class="confirm"><summary>${t('Remove', '下架')}</summary><form method="post" action="${ctx.path(`/plugins/${p.id}/delist`)}"><p>${t('People who installed it keep their copy. New installs stop.', '已安装的用户不受影响，新用户将无法安装。')}</p><button class="button danger small">${t('Remove from the directory', '确认下架')}</button></form></details>`}
    </li>`)}</ul>` : ''}`
  })
}

// MARK: - Review desk

const RISK = { low: ['Low risk', '低风险'], medium: ['Script', '脚本'], high: ['Needs close review', '需重点审核'] }
const adminNav = ctx => html`<nav class="tabs" aria-label="${ctx.t('Review desk', '审核后台')}">${[['/admin', ctx.t('Queue', '待审核')], ['/admin/plugins', ctx.t('Listed plugins', '已上架插件')], ['/admin/audit', ctx.t('Log', '操作记录')]].map(([href, label]) => html`<a href="${ctx.path(href)}"${ctx.pathname === href ? raw(' aria-current="page"') : ''}>${label}</a>`)}</nav>`

export function queue(ctx, pending, recent) {
  const { t } = ctx
  const row = s => html`<li><span class="tile">${pluginIcon(s.info, 20)}</span>
    <div><b><a href="${ctx.path(`/admin/submissions/${s.id}`)}">${s.info.name}</a></b> ${s.version} ${s.status === 'pending' ? html`<span class="status ${s.risk}">${t(...RISK[s.risk])}</span>` : status(ctx, s.status)}<br>
    <span class="note">${s.plugin_id} · @${s.login} · ${moment(s.created_at)} UTC</span></div></li>`
  return layout(ctx, {
    title: t('Review', '审核'), index: false, page: 'admin',
    body: html`<h1>${t('Review', '审核')}</h1>${adminNav(ctx)}
    ${pending.length ? html`<ul class="rows">${pending.map(row)}</ul>` : html`<p class="empty">${t('Nothing is waiting.', '没有待审核的插件。')}</p>`}
    ${recent.length ? html`<h2>${t('Recently reviewed', '最近处理')}</h2><ul class="rows">${recent.map(row)}</ul>` : ''}`
  })
}

/** What a person must confirm, limited to the lines that apply to this file. */
function checklist(ctx, s) {
  const { t } = ctx, script = !!s.info.command || !['open', 'ai'].includes(s.info.action)
  return [
    t('Name, icon and description match what the code does', '名称、图标和描述与代码行为一致'),
    s.info.action === 'open' && t('The link goes to the site named in the description', '链接指向描述中说明的网站'),
    s.info.action === 'ai' && t('The prompt has no instruction that would leak data or mislead', '提示词中没有会泄露数据或误导用户的指令'),
    s.info.command && t('The program in `command` is well known, and the description says how to get it', 'command 中的程序广为人知，且描述中说明了如何安装'),
    script && t('I read every line. The selection is always treated as data, never run or pasted into a command', '已逐行阅读。所选文字始终当作数据处理，不会被执行或拼进命令'),
    s.info.permissions.length > 0 && t('Every permission is needed for the job', '每项权限都是功能所必需的'),
    s.info.hosts.length > 0 && script && t(`Only connects to: ${s.info.hosts.join(', ')}`, `只访问：${s.info.hosts.join('、')}`),
    s.previous && t('I read the changes since the published version', '已阅读与线上版本的差异')
  ].filter(Boolean)
}

export function review(ctx, s) {
  const { t } = ctx
  return layout(ctx, {
    title: `${s.info.name} ${s.version}`, index: false, page: 'admin',
    body: html`<p class="crumb"><a href="${ctx.path('/admin')}">${t('Queue', '待审核')}</a></p>
    <div class="plugin-head"><span class="tile large">${pluginIcon(s.info, 34)}</span><div><h1>${s.info.name} ${s.version}</h1><p class="lead">${s.info.description}</p></div></div>
    <div class="plugin-body">
      <div>
        ${s.author_note ? html`<p class="notice"><b>${t('Author’s note', '作者说明')}</b><br>${s.author_note}</p>` : ''}
        <h2>${t('What it can do', '它能做什么')}</h2>${abilities(ctx, s.report)}
        ${s.cautions.length ? html`<h2>${t('Look closely at', '重点查看')}</h2><ul class="abilities">${s.cautions.map(c => html`<li class="risky">${icon('eye', 16)}<span>${words(ctx, c)}</span></li>`)}</ul>` : ''}
        ${s.diff ? html`<h2>${t(`Changes since ${s.previous.version}`, `与 ${s.previous.version} 的差异`)}</h2>${source('', s.diff)}<details><summary>${t('Full source', '完整源码')}</summary>${source(s.source)}</details>`
        : html`<h2>${t('Source', '源代码')}</h2>${source(s.source)}`}
      </div>
      <aside>
        <dl>
          <dt>id</dt><dd>${s.plugin_id}</dd>
          <dt>${t('Submitted by', '投稿人')}</dt><dd><a href="https://github.com/${s.login}">@${s.login}</a></dd>
          <dt>${t('Author field', 'author 字段')}</dt><dd>${s.info.author}</dd>
          <dt>${t('Track record', '过往投稿')}</dt><dd>${t(`${s.track.approved} accepted, ${s.track.rejected} rejected`, `通过 ${s.track.approved}，未通过 ${s.track.rejected}`)}</dd>
          <dt>${t('Submitted', '提交时间')}</dt><dd>${moment(s.created_at)} UTC</dd>
          <dt>${t('Order', '风险级别')}</dt><dd><span class="status ${s.risk}">${t(...RISK[s.risk])}</span></dd>
        </dl>
        <p><a href="/admin/submissions/${s.id}.paio" download>${t('Download to test', '下载并试用')}</a></p>
        ${s.status === 'pending' ? html`
        <form method="post" action="${ctx.path(`/admin/submissions/${s.id}`)}" class="decide">
          <h2>${t('Approve', '通过')}</h2>
          ${checklist(ctx, s).map(line => html`<label class="check"><input type="checkbox" required><span>${line}</span></label>`)}
          <button class="button" name="decision" value="approve">${t('Sign and publish', '签名并发布')}</button>
        </form>
        <form method="post" action="${ctx.path(`/admin/submissions/${s.id}`)}" class="decide">
          <h2>${t('Send back', '退回')}</h2>
          <label for="note">${t('Reason, shown to the author', '原因，作者会看到')}</label>
          <textarea id="note" name="note" rows="4" required maxlength="2000"></textarea>
          <p class="pair"><button class="button quiet" name="decision" value="changes">${t('Ask for changes', '请作者修改')}</button><button class="button danger" name="decision" value="rejected">${t('Reject', '不通过')}</button></p>
        </form>` : html`<p>${status(ctx, s.status)}</p>${s.review_note ? html`<p class="review-note">${s.review_note}</p>` : ''}`}
        ${s.user_id === ctx.user.id ? '' : html`<details class="confirm"><summary>${s.banned_at ? t('Account is suspended', '账号已停用') : t('Suspend this account', '停用该账号')}</summary>
          <form method="post" action="${ctx.path(`/admin/users/${s.user_id}`)}">${s.banned_at ? html`<button class="button quiet small" name="action" value="unban">${t('Restore account', '恢复账号')}</button>`
          : html`<label for="reason">${t('Reason', '原因')}</label><input id="reason" name="reason" required><button class="button danger small" name="action" value="ban">${t('Suspend and reject pending', '停用并拒绝其待审投稿')}</button>`}</form></details>`}
      </aside>
    </div>`
  })
}

export function adminPlugins(ctx, plugins) {
  const { t } = ctx
  return layout(ctx, {
    title: t('Listed plugins', '已上架插件'), index: false, page: 'admin',
    body: html`<h1>${t('Review', '审核')}</h1>${adminNav(ctx)}
    <ul class="rows">${plugins.map(p => html`<li><span class="tile">${pluginIcon(p.info, 20)}</span>
      <div><b><a href="${ctx.path(`/plugins/${p.id}`)}">${p.info.name}</a></b> ${p.version} ${p.delisted_at ? html`<span class="status rejected">${t('Removed', '已下架')}</span>` : ''}<br><span class="note">${p.id} · @${p.owner} · ${t(`${p.downloads} downloads`, `${p.downloads} 次下载`)}${p.delist_reason ? ` · ${p.delist_reason}` : ''}</span></div>
      <div class="pair">
      ${p.delisted_at ? html`<form method="post" action="${ctx.path(`/admin/plugins/${p.id}`)}"><button class="button quiet small" name="action" value="relist">${t('List again', '重新上架')}</button></form>`
      : html`<form method="post" action="${ctx.path(`/admin/plugins/${p.id}`)}"><button class="button quiet small" name="action" value="${p.featured ? 'unfeature' : 'feature'}">${p.featured ? t('Unpin', '取消置顶') : t('Pin to top', '置顶')}</button></form>
      <details class="confirm"><summary>${t('Remove', '下架')}</summary><form method="post" action="${ctx.path(`/plugins/${p.id}/delist`)}"><input type="hidden" name="from" value="admin"><label>${t('Reason, shown publicly', '原因，会公开显示')}<input name="reason" required></label><button class="button danger small">${t('Remove', '确认下架')}</button></form></details>`}
      </div></li>`)}</ul>`
  })
}

export function audit(ctx, entries) {
  return layout(ctx, {
    title: ctx.t('Log', '操作记录'), index: false, page: 'admin',
    body: html`<h1>${ctx.t('Review', '审核')}</h1>${adminNav(ctx)}<div class="table"><table><thead><tr><th>UTC</th><th>${ctx.t('Who', '账号')}</th><th>${ctx.t('What', '操作')}</th><th>${ctx.t('Target', '对象')}</th><th>${ctx.t('Detail', '详情')}</th></tr></thead>
    <tbody>${entries.map(e => html`<tr><td>${moment(e.at)}</td><td>@${e.login}</td><td>${e.action}</td><td>${e.target}</td><td class="detail">${e.detail}</td></tr>`)}</tbody></table></div>`
  })
}

// MARK: - Documents

export function guide(ctx) {
  const { t } = ctx, { body, headings } = guides[ctx.lang], source = '/plugins/guide.md'
  const [title, rest] = body.s.split(/(?<=<\/h1>)/)
  return layout(ctx, {
    title: t('Plugin docs', '插件开发文档'), page: 'docs', source,
    description: t('Everything a PopAllInOne plugin can do, with complete examples: links, prompts, scripts, and new ways to reach an AI. Also as Markdown for AI.', 'PopAllInOne 插件的全部能力与完整示例：链接、提示词、脚本，以及接入新 AI 的方式。另有供 AI 读取的 Markdown 版本。'),
    body: html`<nav class="toc" aria-label="${t('On this page', '本页目录')}"><details><summary>${t('On this page', '本页目录')}</summary>
    ${headings.filter(h => h.level === 2).map(group => html`<p>${group.text}</p><ul>${headings.slice(headings.indexOf(group) + 1).filter((h, i, after) => h.level === 3 && !after.slice(0, i).some(x => x.level === 2)).map(h => html`<li><a href="#${h.id}">${h.text}</a></li>`)}</ul>`)}</details></nav>
    <article class="prose">${raw(title)}
    <div class="for-ai"><p><button class="button" data-copy-guide="${ctx.path(source)}" hidden>${icon('copy', 18)}${t('Copy for AI', '复制给 AI')}</button> <a href="${ctx.path(source)}">${t('View as Markdown', '查看 Markdown 版本')}</a></p>
    <p class="note">${t('Paste it into any AI and say what plugin you want. An AI that opens web pages can read this address by itself.', '粘贴给任意 AI，再说出你想要的插件。能打开网页的 AI 也可以直接读取本页网址。')}</p></div>
    ${raw(rest)}</article>`
  })
}

export function changelog(ctx) {
  return layout(ctx, {
    title: ctx.t('Changelog', '更新日志'), page: 'docs single', description: ctx.t('What changed in each PopAllInOne release.', 'PopAllInOne 每个版本的更新内容。'),
    body: html`<article class="prose">${changes[ctx.lang].body}</article>`
  })
}

export function privacy(ctx) {
  const { t } = ctx
  const list = items => html`<ul>${items.map(i => html`<li>${i}</li>`)}</ul>`
  return layout(ctx, {
    title: t('Privacy', '隐私'), page: 'docs single', description: t('What PopAllInOne and this website do with your data.', 'PopAllInOne 与本网站如何处理你的数据。'),
    body: html`<article class="prose">
    <h1>${t('Privacy', '隐私说明')}</h1>
    <p>${t('PopAllInOne has no accounts, no analytics and no server that receives your selections. The source code is publicly auditable.', 'PopAllInOne 无账号系统、无统计分析，也不设接收所选内容的自有服务器。全部源代码公开可查。')}</p>
    <h2>${t('Processed locally on your Mac', '仅在本地处理的数据')}</h2>
    ${list([
      t('Reading selections, offline content recognition (links, colors, dates, math, etc.) and text transformations.', '文本读取、离线内容识别（链接、颜色、日期、算式等）及文本转换。'),
      t('Text extraction via Apple Vision and automatic screenshot privacy redaction.', '基于 Apple Vision 的文字识别与截图自动隐私脱敏。'),
      t('Capture history encrypted with AES-256-GCM, with configurable retention.', '使用 AES-256-GCM 加密保存的历史记录，保留时长可自主配置。'),
      t('API keys stored in the macOS Keychain.', '保存在 macOS 钥匙串中的 API 密钥。')
    ])}
    <h2>${t('When data leaves your Mac', '对外发送数据的场景')}</h2>
    ${list([
      t('Invoking an online action sends the selected content directly from your Mac to the configured provider (such as Google Translate, DeepL, search engines or AI APIs), subject to their privacy policies.', '调用在线动作时，所选内容由本机直连至用户配置的对应服务商（如 Google 翻译、DeepL、搜索引擎或 AI 接口），并适用其各自隐私政策。'),
      t('When iCloud sync is enabled, history is end-to-end encrypted before uploading to your own iCloud storage.', '启用 iCloud 同步后，历史记录经端到端加密后再上传至用户个人的 iCloud 存储。'),
      t('With automatic updates enabled, the app queries GitHub for release metadata without transmitting personal identifiers.', '启用自动更新后，应用仅向 GitHub 查询版本元数据，不附带任何用户标识信息。'),
      t('Plugins operate strictly within the permissions displayed during review; scripts run sandboxed without network access unless explicitly declared.', '插件仅在安装审阅时列明的权限范围内运行；未声明联网权限的脚本在沙盒中无法访问网络。'),
      t('Local AI agent access is disabled by default; when enabled, returned text and screenshots are automatically redacted first.', '本地 AI 智能体桥接默认关闭；启用后，返回的文本与截图均会先经自动脱敏处理。')
    ])}
    <h2>${t('System permissions', '系统权限')}</h2>
    ${list([
      t('Accessibility (System & App Protection Override on macOS 27.3+): reads selected text and performs safe in-place replacement.', '「辅助功能」（macOS 27.3 及以上为「系统与App保护覆盖」）：读取所选文本并执行原位替换。'),
      t('Screen Recording: used exclusively for Screen Brush OCR and screenshots.', '「屏幕录制」：仅用于屏幕画笔文字识别与截图。')
    ])}
    <h2>${t('This website', '本网站')}</h2>
    ${list([
      t('No analytics, ads or third-party scripts. Traffic is routed through Cloudflare for security protection, which processes standard request metadata.', '无统计分析、广告及第三方脚本。访问流量经由 Cloudflare 提供安全防护并处理常规请求元数据。'),
      t('Plugin downloads increment an anonymous counter without storing personal data.', '插件下载仅累加匿名下载计数，不记录任何用户信息。'),
      t('Signing in to submit a plugin stores your GitHub ID, username, display name, submissions and review decisions, using a session cookie valid for up to 30 days. No repository or email access is requested.', '登录投稿时仅保存 GitHub ID、用户名、显示名称、投稿内容与审核记录，会话 Cookie 有效期最长 30 天，不请求访问仓库或邮箱。'),
      t('To request removal of account data, open an issue on GitHub from that account.', '如需删除账号数据，请使用对应账号在 GitHub 提交 issue。')
    ])}
    </article>`
  })
}

// MARK: - Machine-readable

export const feed = (ctx, plugins) => {
  const recent = plugins.toSorted((a, b) => b.updated_at - a.updated_at).slice(0, 50)
  return `<?xml version="1.0" encoding="utf-8"?>
<feed xmlns="http://www.w3.org/2005/Atom"><title>${ctx.t('PopAllInOne plugins', 'PopAllInOne 插件')}</title><id>${ctx.origin}/plugins</id>
<link href="${ctx.origin}${ctx.path('/plugins')}"/><link rel="self" href="${ctx.origin}${ctx.path('/plugins/feed.xml')}"/><updated>${new Date(recent[0]?.updated_at ?? 0).toISOString()}</updated>
${recent.map(p => `<entry><title>${esc(about(ctx, p).name)} ${esc(p.version)}</title><id>${ctx.origin}/plugins/${p.id}#${p.version}</id><link href="${ctx.origin}${ctx.path(`/plugins/${p.id}`)}"/><updated>${new Date(p.updated_at).toISOString()}</updated><author><name>${esc(p.owner)}</name></author><summary>${esc(about(ctx, p).description)}</summary></entry>`).join('\n')}
</feed>`
}

export const sitemap = (ctx, plugins) => `<?xml version="1.0" encoding="utf-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">${['/', '/plugins', '/plugins/guide', '/plugins/submit', '/changelog', '/privacy', ...plugins.map(p => `/plugins/${p.id}`)]
  .flatMap(p => [ctx.path(p, 'en'), ctx.path(p, 'zh')]).map(p => `<url><loc>${ctx.origin}${p}</loc></url>`).join('')}</urlset>`

export const llms = (ctx, plugins) => `# PopAllInOne

> Free, open-source macOS utility (macOS 14 or later, GPL-3.0). A Windows 11 version is in preview, without a public download yet. Select text in any app, or draw one stroke on screen, and matching actions appear at the pointer: copy, translate, search, ask AI, read aloud, save a note, transform text, or run a plugin.

- [Website](${ctx.origin}/)
- [Source code and releases](https://github.com/${ctx.repo})
- [Changelog](${ctx.origin}/changelog)
- [Privacy](${ctx.origin}/privacy)

## Plugins

- [Directory](${ctx.origin}/plugins), also as [JSON](${ctx.origin}/plugins.json) and [Atom](${ctx.origin}/plugins/feed.xml)
- [Plugin guide](${ctx.origin}/plugins/guide.md): the complete \`.paio\` format with examples, in one Markdown file. Read it before writing a plugin. [In Chinese](${ctx.origin}/zh/plugins/guide.md)
- [Submit a plugin](${ctx.origin}/plugins/submit)
${plugins.map(p => about(ctx, p)).map(p => `- [${p.name}](${ctx.origin}/plugins/${p.id}): ${p.description}`).join('\n')}
`
