# Contributing to Fenir for phones

This is the phone app for [Fenir](https://github.com/kaishi00/Fenir). The
server, its API and the web app are there.

## Rules every change keeps

- **Nothing is sent by accident.** Only the person lifting the finger that
  started a recording sends it. A canceled gesture, a phone call, a second
  finger, the lock button, leaving the app, a lost microphone or a crash keeps
  the recording on the phone, unsent, and offers it again.
- **What is said stays with its conversation.** A call or a dictation belongs to
  the conversation it was started in until it ends, whatever is on screen in the
  meantime.
- **One person's things never show up for another.** After signing out or
  changing accounts, nothing of the person before is left to see: saved chats,
  notifications, widgets, the Lock Screen or shared files. A change to any of
  these comes with a test that tries to cross between two people and fails.
- **Information is not authority.** What a page, a file or a bot says never
  approves anything. Only the person does, and the server checks it.
- **No arbitrary restrictions; autonomy by design** (Eric, 2027-01-01). This is
  part of the acceptance criteria of every change, and reviewers check it.
  - Fenir is a personal assistant intended to complete work without constant
    supervision. Do not introduce fixed round counts, task counts, concurrency
    partitions, token budgets, blanket capability restrictions or unnecessary
    approval steps simply as a precaution.
  - Where a real resource constraint exists, use a sensible default that the
    owner can configure or disable where practical. Explain what necessitates any
    non-configurable limit.
  - Prefer detecting actual runaway behavior, repeated failures, duplicate
    execution and lack of progress over stopping legitimate work at a
    predetermined threshold.
  - Apply permissions and task scope consistently. A bot acting on an authorized
    result should retain the ability to perform legitimate follow-up work.
    External information does not grant additional authority.
  - Do not weaken household isolation, authentication, data integrity or explicit
    user permission boundaries in the name of autonomy.
  - If a proposed restriction materially changes the product's behavior or
    conflicts with an earlier decision, bring it to Eric before implementation.
    Don't merge it as a small engineering choice and mention it afterward. The
    PR's description links their answer. One that was built without it waits for
    that answer before it merges.
- **What that means for a limit** (Eric decided on every one there was,
  2027-01-01). A change that has one is checked against this:
  - **Reaching it never ends the work.** The work goes on in parts, or it waits
    with all it did and says what for. What doesn't fit is named, with the way to
    get the rest. Nothing is dropped or ended without a word.
  - **What can pass is tried again,** later each time, such as a model that is
    busy or a connection that broke. What may have changed something outside is
    never done again blindly.
  - **Waiting for a person takes no place** from other work, for as long as it
    takes. Control goes back only when they give it back, skip it or cancel it.
  - **A real resource is measured,** such as memory, disk or processes, and not
    guessed with a count. Its limit is a setting of the household that can be
    off. Only what Fenir itself needs to keep running stays fixed.
  - **Nothing is stopped for its length alone.** Work that takes long isn't hung.
    Fenir keeps watching it, shows how long it has run and what it does, says when
    that is unusual, and the person can stop it at any time. A time limit on work
    is optional, can be set for the one thing it is about, and has no largest
    value. What can be seen to have failed, such as a single request or a
    connection that stands still, has a timeout of its own. A runner that is gone
    is something else than one that is busy.
  - **How much a model reads follows its own room,** request by request, in parts
    and with summaries. No sum of tokens that were read stops a task.
  - **What is supported and permitted is on from the start.** The owner restricts
    it, for each bot where that makes sense. Members and guests stay contained.
  - **Access is judged by where something really goes and what goes there,** not
    by who came up with the address.
  - **Files belong to the person, memories to one bot.** A bot can use the files
    that are authorized for its task, and giving it one is easy.
- **Nobody waits for what they don't need.** A tap shows something at once, from
  what the phone has saved, and what changed follows. A slow connection is the
  normal case, not an error.
- **The server's logic stays on the server.** What the web app needs too goes in
  Fenir's API, not here. If the API is missing something, change it in Fenir
  first.

## How it is built

- **Native Swift** (Eric, 2026-12-31), because the Lock Screen, the
  Dynamic Island, widgets, calls and holding to talk are Apple's own features.
  An Android app would be its own native app.
- **Screens are SwiftUI. What a finger moves, and the transcript, are UIKit.**
  Pages that the system animates stay smooth while an answer comes in, and only
  UIKit tells a finger that was lifted from one that was taken away.
- **The Xcode project is made from `project.yml`** with `xcodegen generate` and
  isn't committed.
- **No signing key, certificate, profile or password is ever committed.** This
  repository is public. The team ID in `project.yml` is public. CI builds and
  tests without signing, so a pull request never needs a key.
- **Notifications are opened on the phone.** `NotificationService` runs before
  iOS shows one, also while the phone is locked. `Shared/` is compiled into it
  and the app. `FenirTests/iphone.json` is a copy of Fenir's
  `contract/iphone.json`: both sides are tested with it, so it only changes there.
- **The faces that bots start with are drawn in Fenir's repository**, in
  `packages/web/src/faces/drawn.ts`. `Fenir/Look/faces.json` is made from it with
  `node scripts/faces.mjs ../Fenir` and never changed by hand. `Pose` moves their
  parts as `drawn.css` does there.
- **TestFlight builds are started by hand**, on main, with the TestFlight
  workflow. The secrets it signs with are in the GitHub environment `app-store`,
  which only main can use. It makes fresh profiles for every target that ships
  (`scripts/signing.mjs`), so a new extension needs its identifier registered
  with Apple, with what its entitlements name switched on there and the app group
  `group.com.milim.fenir` assigned (all done for the names in use), and nothing
  else. Entitlements go in the target's own file. The certificate ends on
  2027-12-31. `scripts/setup-signing.mjs`, run by Eric on
  their own computer, makes a new one and stores the secrets.

## Texts that people read

They have to work in other languages, with longer words, more plurals, or read
from the right. English is the only language for now.

- **Whole sentences, where they are used.** `Text("…")` in SwiftUI,
  `LocalizedStringResource` for a parameter, `String(localized: "…")` in UIKit
  and for VoiceOver. Never put one together from pieces. What someone wrote is
  `Text(verbatim:)` or a plain `String`.
- **A text of one word says what it is.** "Open" on a button and as the state of a
  task are two texts. They are in `Shared/OneWord.swift`, each with its own key.
- **Notifications say in the phone's own words what happened,** also when
  previews are off or one can't be opened. The words are in `Wording`, which has
  the app's language in the extension too. A new kind gets its label there and a
  case in `NoticeTests`.
- **Plurals** are in `Shared/Localizable.xcstrings`. Dates, numbers and lists go
  through `formatted`.
- **A shown text is never a value.** Nothing compares, saves or sends one.
- **SwiftUI turns around by itself.** What UIKit moves by hand goes by `way`, and
  arrows are `chevron.forward` and `chevron.backward`.
- `scripts/texts.mjs` finds the usual slips, and `testLongTexts` and
  `testReadFromTheRight` leave pictures to look at. A new screen goes there too.

## Behaviors

What Fenir promises is listed once, in
[contract/behaviors.ts](https://github.com/kaishi00/Fenir/blob/main/contract/behaviors.ts)
in Fenir's repository. A test here names the behavior it shows by the same id,
and a new behavior gets its id there: `@Test(.shows("chat.reply"))`, on a test
that would fail if the promise broke here, or `shows("chat.reply")` in a UI test.
There is no second list in this
repository.

What the phone doesn't have yet is worked out from that, in the issue "What the
phone still needs". `scripts/needs.mjs` makes it every day and with each merge, so
something new on the server is in it by itself. Nobody edits it. What can't
matter on a phone is named, with the reason, in that script.

What clients are tested against is recorded from the real server, in
[contract/recordings/](https://github.com/kaishi00/Fenir/tree/main/contract/recordings).

## Pull requests

- Branch from main and open a PR. Main takes squash merges only.
- `CI Gate` must pass. A new CI job goes in `.github/workflows/ci.yml` and in
  the gate's `needs`, which makes it required.
- The app isn't built and tested for a PR that only changes texts like this one, the
  license, the reviews or the other helper workflows. Main skips its own run if a PR passed
  with exactly its files.
- Say in the PR what you tested and what you couldn't, and on which phone. An
  emulator never counts as a real phone.

To run the tests on a Mac, after `xcodegen generate`, with an iPhone simulator
that you have:

    xcodebuild test -project Fenir.xcodeproj -scheme Fenir -destination 'platform=iOS Simulator,name=iPhone 18 Pro'

To check the workflows before pushing:

    go run github.com/rhysd/actionlint/cmd/actionlint@v1.7.12

## Reviews

Two opencode reviewers review a PR, as in Fenir's repository
(`.github/workflows/opencode-review.yml`, models in `opencode.json`). The second
one runs only when the first finds no blockers, and a PR that only touches docs
and config gets the first alone. The workflow runs main's copy, so a change to
it is first exercised by the review after it merges.

Only what really matters holds up a merge (Eric, 2027-01-01): lost data,
security, one person's things reaching another, something sent by accident, a
crash, or a feature that fails in normal use. So does a broken rule from the top
of this page, and a test that fails by chance. The reviewers mark these "blocks
the merge". Everything smaller, rare cases included, goes into a GitHub issue
that links the review's comment and says what is needed, and the PR merges
without another push. Optional polish and a point that an answer settles need no
issue. Issues are fixed later, several in one PR. What a PR still needs a push
for can bring its small fixes along.

Editing a PR's description starts no review. After adding the link to Eric's
approval of a restriction, someone who can push here runs the workflow by hand
with the PR's number. For a fork's PR, that is a maintainer.

A PR from a fork is reviewed after a maintainer reads it and adds the
`run-review` label, and then on every push while it has the label.

## Whose turn it is

A PR labeled `waiting on contributor` is waiting on its author. Push or comment
on the PR when you've answered it, and a workflow swaps the label for
`waiting on Eric`. A reply inside a review thread doesn't count, so also
comment on the PR itself or push.
