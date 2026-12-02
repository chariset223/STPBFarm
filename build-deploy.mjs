import { cp, mkdir, rm, writeFile } from 'node:fs/promises'
import { spawnSync } from 'node:child_process'

for (const portal of ['Administrator', 'Customer']) {
  const result = spawnSync('npm', ['run', 'build'], { cwd: new URL(`./${portal}/`, import.meta.url), stdio: 'inherit', shell: process.platform === 'win32' })
  if (result.status !== 0) process.exit(result.status || 1)
}

await rm(new URL('./dist/', import.meta.url), { recursive: true, force: true })
await mkdir(new URL('./dist/employee/', import.meta.url), { recursive: true })
await mkdir(new URL('./dist/customer/', import.meta.url), { recursive: true })
await cp(new URL('./Administrator/dist/', import.meta.url), new URL('./dist/employee/', import.meta.url), { recursive: true })
await cp(new URL('./Customer/dist/', import.meta.url), new URL('./dist/customer/', import.meta.url), { recursive: true })
await writeFile(new URL('./dist/index.html', import.meta.url), '<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="refresh" content="0;url=/customer/"><title>S.T.P.B Crop & Plant Farm</title></head><body><a href="/customer/">Customer portal</a> · <a href="/employee/">Employee portal</a></body></html>')
console.log('Combined deployment prepared in dist/ with /customer/ and /employee/ routes.')
