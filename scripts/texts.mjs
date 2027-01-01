// Finds texts that no translator would ever see, and what doesn't turn around where people read from the right.
import { globSync, readFileSync } from "node:fs"

// What only a test shows, and what stands in for a server until there is one.
const not = ["Fenir/Away/AwayTrial.swift", "Fenir/Away/Far.swift", "Fenir/MadeUp/MadeUp.swift"]
const slips = [
  [/\b(accessibility(Label|Value|Hint)|title|placeholder) = "[^"\\]*[a-z]{2}/i, "say it with String(localized:)"],
  [/\b(UIAction|UIMenu|UNNotificationAction|UIAlertAction)\([^\n]*title: "/, "say it with String(localized:)"],
  [/\bAnnouncement\("|argument: "[A-Z]/, "say it with String(localized:)"],
  [/\\\([^()"]*\? "[^"]*" : "/, "two whole sentences instead of one with a choice inside"],
  [/== 1 \? "|" : "s"/, "plurals go in Shared/Localizable.xcstrings"],
  [/dateFormat = |Locale\(identifier: "/, "dates and numbers go through formatted()"],
  [/"(chevron|arrow)\.(left|right)"/, "use .forward or .backward"],
  [/textAlignment = \.(left|right)\s*$|\b(left|right)Anchor\b/, "go by leading, trailing or way"],
]
// One word can mean several things, so it has a key that says which: Shared/OneWord.swift.
const oneWord = /(?<!verbatim: )"\p{Lu}\p{Ll}[\p{L}’]*"/u, names = /"(Fenir|Base|Anthropic|OpenAI|Google|OpenRouter|ChatGPT|Claude|Parallel|SearXNG|Firecrawl)"/g
let found = 0
for (const file of globSync("{Fenir,Shared,NotificationService}/**/*.swift").map((f) => f.replaceAll("\\", "/")).filter((f) => !not.includes(f)).sort())
  readFileSync(file, "utf8").split("\n").forEach((line, at) => {
    if (line.trim().startsWith("//")) return
    for (const [slip, instead] of slips) if (slip.test(line)) { found++; console.log(`::error file=${file},line=${at + 1}::${line.trim().slice(0, 120)}  (${instead})`) }
    if (file !== "Shared/OneWord.swift" && !line.includes("defaultValue: ") && oneWord.test(line.replace(names, "").replace(/comment: "[^"]*"/, ""))) { found++; console.log(`::error file=${file},line=${at + 1}::${line.trim().slice(0, 120)}  (one word: give it a key that says what it is, in Shared/OneWord.swift)`) }
  })
if (found) process.exit(1)
