// Copies what the connection is tested with from Fenir's repository, where it is recorded from the real server, and
// what Fenir's own code makes of it. So this app and the web app can't come to different ends.
//   node scripts/recordings.mjs ../Fenir     after pnpm install there, with Node 24 or later
import { execFileSync } from "node:child_process"
import { readFileSync, writeFileSync } from "node:fs"
import path from "node:path"
import { pathToFileURL } from "node:url"

const names = ["address", "answer-in-pieces", "bots", "failed-answer", "first-chat", "interrupted", "long-away", "own-bots", "read", "reconnect", "reminders", "scheduled", "sign-in", "stop", "task", "tasks", "tools", "two-people", "web", "while-working"]
const fenir = path.resolve(process.argv[2] ?? "../Fenir")
const { play } = await import(pathToFileURL(path.join(fenir, "contract/recording.ts")).href)
const by = (all, f) => Object.fromEntries(Object.entries(all).map(([id, x]) => [id, f(x)]))
const end = ({ bots, chats, messages, reload }) => ({
  bots: by(bots, (b) => b.n), chats: by(chats, (c) => [String(c.n), c.doing, c.title]), messages: by(messages, (all) => all.map((m) => [m.id, String(m.n), m.from, m.state ?? "", m.text])), reload,
})
const lines = names.map((name) => {
  const recording = JSON.parse(readFileSync(path.join(fenir, "contract/recordings", `${name}.json`), "utf8"))
  return `${JSON.stringify(name)}: ${JSON.stringify({ steps: recording.steps, end: end(play(recording)) })}`
})
writeFileSync(new URL("../FenirTests/recordings.json", import.meta.url), `{\n${lines.join(",\n")}\n}\n`)
console.log(`From Fenir ${execFileSync("git", ["-C", fenir, "rev-parse", "--short", "HEAD"], { encoding: "utf8" }).trim()}`)
