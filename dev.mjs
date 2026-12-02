import { spawn } from 'node:child_process'

const npm = process.platform === 'win32' ? 'npm.cmd' : 'npm'
const children = ['Customer', 'Administrator'].map((portal) => spawn(npm, ['run', 'dev'], {
  cwd: new URL(`./${portal}/`, import.meta.url),
  stdio: 'inherit',
  shell: process.platform === 'win32',
}))

let stopping = false
function stopAll(code = 0) {
  if (stopping) return
  stopping = true
  for (const child of children) if (!child.killed) child.kill()
  process.exitCode = code
}
for (const child of children) child.on('exit', (code) => { if (!stopping) stopAll(code || 0) })
process.on('SIGINT', () => stopAll(0))
process.on('SIGTERM', () => stopAll(0))
