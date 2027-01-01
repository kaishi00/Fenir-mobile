import assert from "node:assert/strict"
import { test } from "node:test"
import { needs, not } from "./needs.mjs"

const promise = (promise) => ({ promise })
const left = Object.fromEntries(Object.values(not).flat().map((id) => [id, promise("The server's.")]))
const fenir = { ...left, "chat.reply": promise("An answer comes."), "account.sign-in": promise("A person signs in.") }

test("what no test shows is missing, and something new on the server is too", () => {
  const tests = { "ChatTests.swift": `@Test(.shows("chat.reply")) func answers() {}` }
  assert.deepEqual(needs(fenir, tests).missing, ["account.sign-in"])
  const later = needs({ ...fenir, "garden.water": promise("The garden is watered.") }, tests)
  assert.deepEqual([later.missing, later.has, later.problems], [["account.sign-in", "garden.water"], ["chat.reply"], []])
  assert.match(later.text, /### Something new\n\n- \[ \] `garden\.water` The garden is watered\./)
})

test("one test can show several, and a test that is off or a comment shows none", () => {
  assert.deepEqual(needs(fenir, { "A.swift": `@Test(.shows("chat.reply", "account.sign-in"))` }).missing, [])
  assert.equal(needs(fenir, { "A.swift": `@Test(.shows("chat.reply"), .disabled("later"))\n  // .shows("account.sign-in")` }).has.length, 0)
  assert.equal(needs(fenir, { "A.swift": `@Test(\n  .shows("chat.reply"),\n  .disabled("later (soon)")\n) func a() {}` }).has.length, 0)
  assert.equal(needs(fenir, { "A.swift": `@Suite(.disabled("later")) struct A {\n  @Test(.shows("chat.reply")) func a() {}\n}` }).has.length, 0)
  assert.deepEqual(needs(fenir, { "A.swift": `@Suite(.disabled("a (b)")) struct A {\n  @Test(.shows("account.sign-in")) func a() { if true {} }\n}\nstruct B { @Test(.shows("chat.reply")) func b() {} }` }).has, ["chat.reply"])
  assert.equal(needs(fenir, { "A.swift": `/* shows("chat.reply") */ let a = "//" // shows("chat.reply")` }).has.length, 0)
  assert.deepEqual(needs(fenir, { "A.swift": `@Test("Says (hi)",\n  .shows("chat.reply"))\n@Test(.disabled("no")) func b() {}` }).has, ["chat.reply"])
})

test("a UI test shows them with a call", () => {
  assert.deepEqual(needs(fenir, { "UI.swift": `func testIt() {\n  shows("chat.reply")\n  // shows("account.sign-in")\n}\nfunc shows(_ promises: String...) {}` }).has, ["chat.reply"])
})

test("a promise that Fenir doesn't have, and one that was left out and is shown, are problems", () => {
  assert.deepEqual(needs(fenir, { "A.swift": `@Test(.shows("chat.replly"))` }).problems, ["Fenir has no promise called chat.replly"])
  const [own] = Object.keys(left)
  assert.equal(needs(fenir, { "A.swift": `@Test(.shows("${own}"))` }).problems.length, 1)
  const { [own]: gone, ...rest } = fenir
  assert.deepEqual(needs(rest, {}).problems, [`Fenir has no promise called ${own}`])
})
