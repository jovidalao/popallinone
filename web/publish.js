// Lists the official plugins kept in this repository: `node publish.js ../Plugins/*.paio`.
// They go through the same checks, signature and log as everything else, as the maintainer's own submissions.
import { readFileSync } from 'node:fs'
import { join } from 'node:path'
import { openStore, compareVersions } from './store.js'
import { check, sign } from './paio.js'

export async function publish(store, maintainer, files) {
  let failed = 0
  store.signIn(maintainer) // makes sure the account row exists
  for (const file of files) {
    const source = readFileSync(file, 'utf8')
    const report = await check(source)
    const listed = report.plugin && store.plugin(report.plugin.id)
    if (listed && report.plugin.version && compareVersions(report.plugin.version, listed.version) <= 0) {
      if (listed.source !== report.source) { failed++; console.error(`✗ ${file}: changed without a higher version`) } else console.log(`· ${report.plugin.id} ${listed.version} is current`)
      continue
    }
    const { submission, report: result } = await store.submit(maintainer, source, 'Official plugin, from the repository')
    if (!submission) { failed++; console.error(`✗ ${file}\n${result.errors.map(e => `  ${e.en}`).join('\n')}`); continue }
    await store.approve(maintainer, submission)
    console.log(`✓ ${result.plugin.id} ${result.plugin.version}`)
  }
  return failed
}

if (import.meta.main) {
  const { DATA_DIR, ADMIN_GITHUB_ID, ADMIN_LOGIN = 'maintainer' } = process.env
  const maintainer = { id: Number(ADMIN_GITHUB_ID), login: ADMIN_LOGIN }
  process.exitCode = await publish(openStore(join(DATA_DIR, 'store.db'), { check, sign, adminId: maintainer.id }), maintainer, process.argv.slice(2)) ? 1 : 0
}
