// Takes over the faces that bots can start with from Fenir, where they are drawn:
//   node scripts/faces.mjs ../Fenir
import { writeFileSync } from "node:fs"
import path from "node:path"
import { pathToFileURL } from "node:url"

const fenir = process.argv[2]
if (!fenir) throw new Error("Say where Fenir's repository is: node scripts/faces.mjs ../Fenir")
const { drawings } = await import(pathToFileURL(path.resolve(fenir, "packages/web/src/faces/drawn.ts")).href)
const all = Object.entries(drawings).map(([id, { name, color, parts }]) => ({ id, name, color, parts }))
writeFileSync(new URL("../Fenir/Look/faces.json", import.meta.url), `${JSON.stringify(all, null, 1)}\n`)
console.log(`${all.length} faces`)
