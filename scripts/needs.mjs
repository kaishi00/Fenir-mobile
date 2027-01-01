// What the phone still needs, worked out anew from what Fenir promises (contract/behaviors.ts in its repository) and
// from the tests here that show a promise. So whatever the server gets shows up as missing by itself.
//   node scripts/needs.mjs <behaviors.ts>     prints the list
// Fails if something here names a promise that Fenir doesn't have.
import { globSync, readFileSync } from "node:fs"
import path from "node:path"
import { pathToFileURL } from "node:url"

/** What no screen of a phone could add to. Everything that isn't here is needed until a test shows it. */
export const not = {
  "The server and its computers keep these by themselves, whichever app is used": [
    "work.recover.no-redispatch", "work.recover.result-arrives", "work.recover.power-loss", "work.disconnect.waits", "work.disconnect.result-arrives",
    "work.shutdown.confirmed", "work.shutdown.restart", "work.stop", "work.local", "work.household", "work.files-go", "work.room", "work.home-closed", "work.contain", "work.loops",
    "authority.person", "settings.live", "chat.long-answer", "web.read", "schedule.quiet", "task.order", "task.tell", "task.ask", "task.helpers", "task.long", "task.recover",
    "bot.personality", "tokens.every-request", "tokens.reuse", "file.seen", "memory.own-bot", "commands.long", "commands.restart", "commands.box",
    "browser.box", "browser.use", "browser.look", "browser.secrets", "update.back", "update.signed",
  ],
  "Only on a computer": ["app.tabs", "browser.app", "browser.shared", "desktop.open", "desktop.own"],
}
const areas = {
  account: "Accounts", household: "Accounts", chat: "Chats", app: "The app itself", bot: "Bots and what they know", profile: "Bots and what they know", memory: "Bots and what they know",
  file: "Files", web: "Web and browser", browser: "Web and browser", commands: "Commands", work: "Commands", task: "Tasks", remind: "Reminders and schedules", schedule: "Reminders and schedules",
  notify: "Notifications", models: "Models and tokens", chatgpt: "Models and tokens", claude: "Models and tokens", tokens: "Models and tokens",
}

/** What is inside the parentheses or braces that open at `at`. */
function inside(text, at) {
  const [opens, closes] = text[at] === "{" ? "{}" : "()"
  let depth = 0, quoted = false
  for (let i = at; i < text.length; i++) {
    if (quoted) { if (text[i] === "\\") i++; else if (text[i] === '"') quoted = false; continue }
    if (text[i] === '"') quoted = true
    else if (text[i] === opens) depth++
    else if (text[i] === closes && --depth === 0) return text.slice(at + 1, i)
  }
  return text.slice(at + 1)
}
/** The promises that the tests in a file show. One that is turned off shows none, and neither does one in a suite that is. In a UI test, which has no traits, it is a call: `shows("chat.reply")`. */
function shownIn(text) {
  let code = text.replace(/"(?:\\.|[^"\\\n])*"|\/\*[^]*?\*\/|\/\/.*/g, (x) => (x[0] === '"' ? x : " "))
  for (const m of [...code.matchAll(/@Suite\s*\(/g)].reverse()) {
    const open = code.indexOf("{", m.index), body = inside(code, open)
    if (/\.disabled\b/.test(inside(code, m.index + m[0].length - 1))) code = code.slice(0, m.index) + code.slice(open + body.length + 1)
  }
  const lists = []
  for (const m of code.matchAll(/@(?:Test|Suite)\s*\(/g)) {
    const traits = inside(code, m.index + m[0].length - 1)
    if (!/\.disabled\b/.test(traits)) for (const s of traits.matchAll(/\.shows\s*\(/g)) lists.push(inside(traits, s.index + s[0].length - 1))
  }
  for (const m of code.matchAll(/(?<![.\w]|func )shows\s*\(/g)) lists.push(inside(code, m.index + m[0].length - 1))
  return lists.flatMap((l) => [...l.matchAll(/"([^"]+)"/g)].map(([, id]) => id))
}

/** `tests`: by file name, what is in it. */
export function needs(behaviors, tests) {
  const shown = new Map(), left = new Set(Object.values(not).flat()), problems = []
  for (const [file, text] of Object.entries(tests)) for (const id of shownIn(text)) shown.set(id, (shown.get(id) ?? new Set()).add(file))
  for (const id of [...shown.keys(), ...left]) if (!Object.hasOwn(behaviors, id)) problems.push(`Fenir has no promise called ${id}`)
  for (const id of shown.keys()) if (left.has(id)) problems.push(`${id} is shown by a test, so take it out of scripts/needs.mjs`)
  const ids = Object.keys(behaviors), missing = ids.filter((id) => !shown.has(id) && !left.has(id)), has = ids.filter((id) => shown.has(id))
  const by = Map.groupBy(missing, (id) => areas[id.split(".")[0]] ?? "Something new"), line = (id) => `\`${id}\` ${behaviors[id].promise}`
  const folded = (title, lines) => `<details><summary>${title}</summary>\n\n${lines.join("\n") || "Nothing yet."}\n\n</details>`
  const text = [
    `The phone has ${has.length} of the ${has.length + missing.length} things that Fenir promises and that matter on a phone.`,
    "This is made by `scripts/needs.mjs` every day and with each merge, so editing it here changes nothing. Something new on the server is in this list as soon as its promise is in Fenir's `contract/behaviors.ts`, and leaves it once a test here shows it.",
    ...[...new Set([...Object.values(areas), "Something new"])].filter((a) => by.has(a)).map((a) => `### ${a}\n\n${by.get(a).map((id) => `- [ ] ${line(id)}`).join("\n")}`),
    folded(`On the phone: ${has.length}`, has.map((id) => `- [x] ${line(id)} (${[...shown.get(id)].join(", ")})`)),
    ...Object.entries(not).map(([why, all]) => folded(`${why}: ${all.length}`, all.filter((id) => Object.hasOwn(behaviors, id)).map((id) => `- ${line(id)}`))),
  ].join("\n\n")
  return { text, problems, missing, has }
}

if (import.meta.main) {
  const { behaviors } = await import(pathToFileURL(path.resolve(process.argv[2])).href)
  const tests = Object.fromEntries(globSync("{FenirTests,FenirUITests}/**/*.swift").sort().map((f) => [path.basename(f), readFileSync(f, "utf8")]))
  const { text, problems } = needs(behaviors, tests)
  console.log(text)
  for (const p of problems) console.error(`::error::${p}`)
  if (problems.length) process.exit(1)
}
