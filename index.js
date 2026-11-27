/**
 * DeskPilot — model-facing tools for driving a Windows desktop.
 *
 * The heavy lifting lives in bin/desktop.ps1 (UI Automation + SendInput).
 * It runs as a long-lived server process that keeps the automation runtime
 * warm: one-shots cost ~600 ms of PowerShell startup each, warm calls are
 * 60-400 ms. A one-shot path remains as a fallback if the server cannot start.
 *
 * @module @local/deskpilot
 */
import { execFile, spawn } from 'node:child_process'
import { dirname, join } from 'node:path'
import { fileURLToPath } from 'node:url'

export const name = 'deskpilot'
export const inject = ['tools']

const SCRIPT = join(dirname(fileURLToPath(import.meta.url)), 'bin', 'desktop.ps1')
const POWERSHELL = ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', SCRIPT]

/** Long-lived helper process, created on first use and replaced after a kill. */
let server = null
let nextId = 1
let everWorked = false
const pending = new Map()

function killServer() {
  if (!server) return
  const victim = server
  server = null
  try { victim.stdin.end() } catch {}
  try { victim.kill() } catch {}
}

function startServer() {
  const child = spawn('powershell.exe', [...POWERSHELL, '-Server'], {
    windowsHide: true,
    stdio: ['pipe', 'pipe', 'pipe'],
  })
  let buffer = ''

  child.stdout.setEncoding('utf8')
  child.stdout.on('data', (chunk) => {
    buffer += chunk
    let index
    while ((index = buffer.indexOf('\n')) >= 0) {
      const line = buffer.slice(0, index).trim()
      buffer = buffer.slice(index + 1)
      if (!line) continue
      let message
      try { message = JSON.parse(line) } catch { continue }
      const waiter = pending.get(message.id)
      if (!waiter) continue
      pending.delete(message.id)
      clearTimeout(waiter.timer)
      if (message.ok) {
        everWorked = true
        waiter.resolve(message.result)
      } else {
        waiter.reject(new Error(message.error ?? 'desktop call failed'))
      }
    }
  })
  child.stdout.on('error', () => {})
  child.stderr.setEncoding('utf8')
  child.stderr.on('data', () => {})
  child.stdin.on('error', () => {})

  const fail = (reason) => {
    for (const [, waiter] of pending) {
      clearTimeout(waiter.timer)
      waiter.reject(Object.assign(new Error(reason), { transport: true }))
    }
    pending.clear()
    if (server === child) server = null
  }
  child.on('exit', (code) => fail(`desktop server exited (${code})`))
  child.on('error', (error) => fail(`desktop server failed: ${error.message}`))
  return child
}

/** One request over the warm pipe; a hung UIA call is killed, not waited on. */
function callServer(action, params, timeoutMs) {
  if (!server) server = startServer()
  const id = nextId++
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      pending.delete(id)
      killServer()
      reject(Object.assign(new Error(`desktop ${action} timed out after ${timeoutMs} ms`), { transport: true }))
    }, timeoutMs)
    pending.set(id, { resolve, reject, timer })
    try {
      server.stdin.write(JSON.stringify({ id, action, ...params }) + '\n')
    } catch (error) {
      pending.delete(id)
      clearTimeout(timer)
      killServer()
      reject(Object.assign(new Error(`desktop server write failed: ${error.message}`), { transport: true }))
    }
  })
}

/** Cold-start fallback: one process per call, same script, same JSON. */
function callOneShot(action, params, timeoutMs) {
  const args = [...POWERSHELL, '-Action', action]
  for (const [key, value] of Object.entries(params)) {
    if (value === undefined || value === null || value === '') continue
    args.push(`-${key[0].toUpperCase()}${key.slice(1)}`, String(value))
  }
  return new Promise((resolve, reject) => {
    execFile('powershell.exe', args, {
      timeout: timeoutMs,
      windowsHide: true,
      maxBuffer: 16 * 1024 * 1024,
    }, (error, stdout, stderr) => {
      if (error) {
        const detail = (stderr || stdout || error.message).trim()
        reject(new Error(`desktop ${action} failed: ${detail.slice(0, 600)}`))
        return
      }
      const text = stdout.trim()
      const line = text.startsWith('{') ? text.slice(text.indexOf('{')) : text
      try {
        resolve(JSON.parse(line))
      } catch {
        reject(new Error(`desktop ${action} returned unreadable output: ${line.slice(0, 400)}`))
      }
    })
  })
}

/**
 * Run one action, preferring the warm server. A transport failure falls back
 * to a fresh process only when the server has never answered, so a click is
 * never replayed onto a different window.
 */
async function call(action, params = {}, timeoutMs = 20_000) {
  try {
    return await callServer(action, params, timeoutMs)
  } catch (error) {
    if (!error.transport) throw error
    killServer()
    if (everWorked) throw error
    return callOneShot(action, params, timeoutMs + 15_000)
  }
}

const textResult = (text) => [{ type: 'text', text }]

const windowParam = (required = false) => ({
  type: 'string',
  required,
  description: 'Window title: a regular expression matched against open window titles, e.g. "Edge" or "记事本". Omit it when the control name alone is unambiguous and the window is already focused.',
})

/**
 * Register the deskpilot tools.
 * @param ctx - registrant context carrying the tool registry.
 */
export function apply(ctx) {
  ctx.tools.register({
    name: 'screen_windows',
    description: 'List the windows currently open on the desktop (process, pid, title). Start here when you need to act on what the user sees.',
    parameters: {
      process: { type: 'string', description: 'Keep only windows whose process name matches this regular expression, e.g. "msedge".' },
    },
    output: {
      schema: {
        type: 'object',
        additionalProperties: false,
        required: ['windows'],
        properties: {
          windows: {
            type: 'array',
            items: {
              type: 'object',
              additionalProperties: false,
              required: ['pid', 'process', 'title'],
              properties: {
                pid: { type: 'integer' },
                process: { type: 'string' },
                title: { type: 'string' },
              },
            },
          },
        },
      },
      render: (_args, value) => textResult(
        value.windows.map((w) => `${w.pid}\t${w.process}\t${w.title}`).join('\n') || 'No windows found.',
      ),
    },
    execute: (args) => call('windows', { process: args.process }),
  })

  ctx.tools.register({
    name: 'screen_capture',
    description: 'Save a screenshot as a PNG and return its path; then read that path with read_image to look at it. Capturing one window keeps text legible; capturing the whole desktop is the fallback. Each capture also deletes screenshots older than 30 minutes (or beyond the newest 20), so nothing lingers; call screen_cleanup when a task is finished.',
    parameters: {
      window: windowParam(),
      x: { type: 'integer', description: 'Left edge of a region in physical screen pixels; needs y, width and height.' },
      y: { type: 'integer', description: 'Top edge of the region.' },
      width: { type: 'integer', description: 'Region width; setting it captures a region instead of a window or desktop.' },
      height: { type: 'integer', description: 'Region height.' },
      scale: { type: 'number', description: 'Enlarge the saved image by this factor (1-3) when the target text is small. Default 1.' },
    },
    output: {
      schema: {
        type: 'object',
        additionalProperties: false,
        required: ['path', 'width', 'height', 'pruned'],
        properties: {
          path: { type: 'string' },
          width: { type: 'integer' },
          height: { type: 'integer' },
          pruned: { type: 'integer' },
        },
      },
      render: (_args, value) => textResult(
        `Saved ${value.path} (${value.width}x${value.height}). Read it with read_image.`
        + (value.pruned > 0 ? ` Removed ${value.pruned} old capture(s).` : ''),
      ),
    },
    execute: (args) => call('capture', {
      window: args.window,
      x: args.x,
      y: args.y,
      width: args.width,
      height: args.height,
      scale: args.scale,
    }, 25_000),
  })

  ctx.tools.register({
    name: 'screen_read',
    description: 'Return a window\'s UI Automation tree as indented text: control type plus label, including page text inside browsers (it falls back to the content view when the control view shows almost nothing, which is where iframe content hides). Radio buttons and checkboxes carry [x]/[ ] state and text fields carry their value, which is what answering a multiple-choice or fill-in question needs. Use it to read content that cannot be copied, and to find control names for screen_click.',
    parameters: {
      window: windowParam(true),
      textOnly: { type: 'boolean', description: 'Keep only labeled text, buttons, inputs and list items. Default true.' },
      max: { type: 'integer', description: 'Maximum lines returned, 20-2000. Default 300.' },
    },
    output: {
      schema: {
        type: 'object',
        additionalProperties: false,
        required: ['text', 'nodes', 'source'],
        properties: {
          text: { type: 'string' },
          nodes: { type: 'integer' },
          source: { type: 'string' },
        },
      },
      render: (_args, value) => textResult(`${value.text}\n-- ${value.nodes} nodes from ${value.source} --`),
    },
    execute: (args) => call('read', {
      window: args.window,
      textOnly: args.textOnly === false ? 'false' : 'true',
      max: args.max ?? 300,
    }),
  })

  ctx.tools.register({
    name: 'screen_click',
    description: 'Click a control by name, or a point in physical screen pixels. Clicking a named control is preferred: it survives scrolling and window moves, it scrolls the control into view when needed, and the platform\'s own invoke/select pattern is used when the control supports one. A named control is retried until it appears or the timeout passes.',
    parameters: {
      window: windowParam(),
      name: { type: 'string', description: 'Control label to click, matched as a regular expression, e.g. "提交" or "^A\\.".' },
      nth: { type: 'integer', description: 'Which match to click when several controls share the label, 1-based. Default 1.' },
      x: { type: 'integer', description: 'Screen x in physical pixels; needs y. Use this instead of name only when no control carries the target text.' },
      y: { type: 'integer', description: 'Screen y in physical pixels.' },
      double: { type: 'boolean', description: 'Double-click instead of single click. Default false.' },
      timeout: { type: 'number', description: 'Seconds to keep looking for the named control before failing. Default 6.' },
    },
    output: {
      schema: {
        type: 'object',
        additionalProperties: false,
        required: ['clicked'],
        properties: {
          clicked: { type: 'string' },
        },
      },
      render: (_args, value) => textResult(`Clicked ${value.clicked}.`),
    },
    execute: (args) => call('click', {
      window: args.window,
      name: args.name,
      nth: args.nth,
      x: args.x,
      y: args.y,
      double: args.double ? 'true' : undefined,
      timeout: args.timeout,
    }),
  })

  ctx.tools.register({
    name: 'screen_type',
    description: 'Type text into whatever control has focus, as real keystrokes. Supports Chinese and works on pages that block clipboard paste. Focus the field first with screen_click. It refuses to type into a password field.',
    parameters: {
      text: { type: 'string', required: true, description: 'The exact text to type, including line breaks.' },
      window: windowParam(),
      replace: { type: 'boolean', description: 'Select all existing content in the focused control first, replacing it. Default false.' },
    },
    output: {
      schema: {
        type: 'object',
        additionalProperties: false,
        required: ['typed'],
        properties: {
          typed: { type: 'integer' },
        },
      },
      render: (_args, value) => textResult(`Typed ${value.typed} characters.`),
    },
    execute: (args) => call('type', {
      text: args.text,
      window: args.window,
      replace: args.replace ? 'true' : 'false',
    }, 60_000),
  })

  ctx.tools.register({
    name: 'screen_key',
    description: 'Send one keyboard chord to a window, in SendKeys notation: ^{TAB}, %{F4}, {ENTER}, {PGDN}, {DEL}.',
    parameters: {
      keys: { type: 'string', required: true, description: 'SendKeys chord, e.g. "^{a}" for select-all or "{PGDN}" to page down.' },
      window: windowParam(),
    },
    output: {
      schema: {
        type: 'object',
        additionalProperties: false,
        required: ['sent'],
        properties: {
          sent: { type: 'string' },
        },
      },
      render: (_args, value) => textResult(`Sent ${value.sent}.`),
    },
    execute: (args) => call('key', { keys: args.keys, window: args.window }),
  })

  ctx.tools.register({
    name: 'screen_scroll',
    description: 'Scroll the window under the cursor with the mouse wheel. Use it for pages or lists that have no scroll control to click.',
    parameters: {
      window: windowParam(),
      notches: { type: 'integer', description: 'Wheel notches: positive scrolls down, negative scrolls up. Default 3.' },
    },
    output: {
      schema: {
        type: 'object',
        additionalProperties: false,
        required: ['scrolled'],
        properties: {
          scrolled: { type: 'integer' },
        },
      },
      render: (_args, value) => textResult(`Scrolled ${value.scrolled} notches.`),
    },
    execute: (args) => call('scroll', { window: args.window, notches: args.notches ?? 3 }),
  })

  ctx.tools.register({
    name: 'screen_cleanup',
    description: 'Delete every screenshot this plugin saved to the temp folder. Call it once a desktop task is finished so screen content does not stay on disk or pile up as cache. It never touches any other file.',
    parameters: {},
    output: {
      schema: {
        type: 'object',
        additionalProperties: false,
        required: ['removed', 'bytes'],
        properties: {
          removed: { type: 'integer' },
          bytes: { type: 'integer' },
        },
      },
      render: (_args, value) => textResult(
        value.removed > 0
          ? `Deleted ${value.removed} screenshot(s), ${(value.bytes / 1048576).toFixed(1)} MB.`
          : 'No screenshots to delete.',
      ),
    },
    execute: () => call('cleanup'),
  })

  // The warm helper process must not outlive the plugin instance.
  try {
    ctx.effect(() => () => killServer())
  } catch {}
}