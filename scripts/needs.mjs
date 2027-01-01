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

/** `tests`: by file name, what is in it. A test shows a promise with `.shows("chat.reply")`. One that is turned off shows nothing. */
export function needs(behaviors, tests) {
  const shown = new Map(), left = new Set(Object.values(not).flat()), problems = []
  for (const [file, text] of Object.entries(tests)) for (const line of text.split("\n")) {
    if (/^\s*\/\/|\.disabled\(/.test(line)) continue
    for (const [, ids] of line.matchAll(/\.shows\(([^)]*)\)/g)) for (const [, id] of ids.matchAll(/"([^"]+)"/g)) shown.set(id, (shown.get(id) ?? new Set()).add(file))
  }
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
