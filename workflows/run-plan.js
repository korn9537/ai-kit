export const meta = {
  name: 'ai-kit-run-plan',
  description: 'Run a multi-commit plan: one ai-kit:committer per batch, one change-reviewer for the whole job after the last commit, CONFIRMED fixes, a re-check and one more round',
  whenToUse: 'Launched by /ai-kit:run-plan from the staged copy that carries the planned batches (commands/run-plan.md)',
  phases: [
    { title: 'Plan review', detail: 'one change-reviewer reads the plan before the first commit: failure modes, claims, conflicts' },
    { title: 'Commit', detail: 'one ai-kit:committer per batch, one at a time' },
    { title: 'Review', detail: 'one change-reviewer over the whole job, after the last commit' },
    { title: 'Fix', detail: 'CONFIRMED findings fixed and re-checked, one more round for what is left' },
  ],
}

// args: { request, plugin, job, repo?, batches } in plan order, batch fields as scripts/lib/plan-file.mjs checkBatch;
// STAGED is filled by plan.mjs stageScript, launch args win. Rules: docs/plan-batching.md §Coordinator pipeline
const STAGED = null
const input = { ...(STAGED || {}), ...((typeof args !== "undefined" && args) || {}) }
const batches = input.batches || []
if (!batches.length || !input.plugin || !input.job) throw new Error('run-plan needs args.plugin, args.job and args.batches')
// the same format githooks/commit-msg accepts: a bad id would fail every committer's commit
if (!/^\d{4}-\d{2}-\d{2}-[a-z0-9]+(-[a-z0-9]+)*$/.test(input.job)) throw new Error(`run-plan args.job is not <yyyy-mm-dd>-<slug>: ${input.job}`)

// the committer's size per batch (docs/plan-batching.md): normal passes no keys, so the agent's frontmatter holds
// (sonnet, medium); never xhigh or max
const SIZES = ['light', 'normal', 'heavy']
const TIERS = { light: { model: 'sonnet', effort: 'low' }, normal: {}, heavy: { model: 'opus', effort: 'high' } }
// a size the workflow does not know (args written by hand) runs as normal
const sizeOf = (s) => (SIZES.includes(s) ? s : 'normal')
const rank = (s) => SIZES.indexOf(sizeOf(s))
// input.maxSize clamps every committer call down to it; an unknown one is ignored, not used as an index
const cap = input.maxSize === undefined ? null : SIZES.includes(input.maxSize) ? input.maxSize : null
if (input.maxSize !== undefined && !cap) log(`maxSize ${JSON.stringify(input.maxSize)} is not light, normal or heavy: ignored, no clamp`)
if (cap) log(`maxSize ${cap}: every committer call runs at ${cap} or below`)
// one tier above, stopping at heavy
const raise = (s) => SIZES[Math.min(rank(s) + 1, SIZES.length - 1)]
const higher = (a, b) => (rank(a) >= rank(b) ? sizeOf(a) : sizeOf(b))
const sized = (planned) => {
  const p = sizeOf(planned)
  const ran = cap && rank(p) > rank(cap) ? cap : p
  return { size: { planned: p, ran }, opts: { ...TIERS[ran], ...input.models?.committer?.[ran] } }
}
// the project's models (ai/kit/config.json, read by plan.mjs): committer by size above, the reviewer here
const REV = { ...input.models?.['change-reviewer'] }
if (input.models) log(`project models apply: ${Object.keys(input.models).join(', ')}`)
const tag = (z) => (z.size.ran === 'normal' ? '' : ` [${z.size.ran}]`)

const COMMIT = {
  type: 'object',
  properties: {
    hash: { type: 'string', description: 'the commit hash, or "" when nothing was committed' },
    files: { type: 'array', items: { type: 'string' } },
    choices: { type: 'array', items: { type: 'string' }, description: 'each choice the brief did not fix' },
    owner: { type: 'array', items: { type: 'string' }, description: 'owner decisions hit and left unanswered' },
    blockers: { type: 'array', items: { type: 'string' }, description: 'what stops a later batch building on it' },
    unmet: { type: 'array', items: { type: 'string' }, description: 'each Done when check not met, and why' },
    notes: { type: 'array', items: { type: 'string' }, description: 'verify results, assumptions, follow-ups' },
    review: { type: 'string', enum: ['review', 'skip'], description: 'the word review-needed.sh printed' },
  },
  required: ['hash', 'files', 'choices', 'owner', 'blockers', 'unmet', 'notes', 'review'],
}
const REVIEW = {
  type: 'object',
  properties: {
    findings: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          where: { type: 'string', description: 'file:line' },
          what: { type: 'string' },
          rule: { type: 'string', description: 'the rule or request it breaks' },
          fix: { type: 'string' },
          verdict: { type: 'string', enum: ['CONFIRMED', 'PLAUSIBLE'] },
          dataRule: { type: 'boolean', description: 'about data or business-rule correctness' },
        },
        required: ['where', 'what', 'rule', 'fix', 'verdict', 'dataRule'],
      },
    },
    reviewed: { type: 'boolean', description: 'false when the diff could not be read (no such commit or repo)' },
    checked: { type: 'string', description: 'what was checked, one line; when not reviewed, why' },
  },
  required: ['findings', 'reviewed', 'checked'],
}

const PLAN_REVIEW = {
  type: 'object',
  properties: {
    findings: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          batches: { type: 'array', items: { type: 'string' }, description: 'the ids of every batch it concerns (a conflict names two)' },
          kind: { type: 'string', enum: ['failure-mode', 'claim', 'conflict'] },
          what: { type: 'string', description: 'what the plan misses, with file:line when read in code' },
          fix: { type: 'string', description: 'what the batch must also do, or its risks must also hold' },
          verdict: { type: 'string', enum: ['CONFIRMED', 'PLAUSIBLE'] },
        },
        required: ['batches', 'kind', 'what', 'fix', 'verdict'],
      },
    },
    reviewed: { type: 'boolean' },
    checked: { type: 'string', description: 'what was checked, one line; when not reviewed, why' },
  },
  required: ['findings', 'reviewed', 'checked'],
}

// one agent edits the repo at a time: commits and fixes queue here
let editor = Promise.resolve()
const exclusive = (fn) => {
  const run = editor.then(fn)
  editor = run.catch(() => {})
  return run
}
const needed = `bash "${input.plugin}/scripts/review-needed.sh"`
const where = input.repo ? `Repo: ${input.repo} (run every command there).` : ''
// one job per user request: every commit of the plan, fixes included, ends with this trailer (shared-checkout.md §Jobs)
const job = `End the commit message with the trailer line \`Job: ${input.job}\` (before any Co-Authored-By line).`
const report = [
  `After the commit run \`${needed} <hash>\` from the project root and put the word it prints in \`review\`.`,
  'Report in the structured output: hash ("" when nothing was committed), files, choices, owner (owner decisions',
  'left unanswered; stop before the code that depends on one), blockers (only what stops a later batch building on',
  'this commit; work a later batch below is planned to do is a note, never a blocker), unmet (each Done when check',
  'not met, and why), notes (verify results, assumptions, follow-ups). Nothing committed: restore the files you',
  'edited, so the next batch starts on a clean tree.',
].join('\n')

// the later batches' titles let the committer tell planned work (a note) from a blocker
const later = (b) => {
  if (b.isJob) return ''
  const rest = batches.slice(batches.indexOf(b) + 1).map((x) => `- ${x.id}: ${x.title}`)
  return rest.length ? ['', 'Later batches of this plan:', ...rest, ''].join('\n') : ''
}
// the Batch trailer lets scripts/continuous.mjs find a commit whose agent died before it could report the hash
const trailer = (b) => `Add the trailer line \`Batch: ${b.id}\` just above the Job trailer.`
// the result the batch must reach, set before the work: the committer builds to it and the reviewer checks it first
const done = (b) => ((b.accept || []).length ? ['Done when:', ...b.accept.map((a) => `- ${a}`)].join('\n') : '')
// a visual batch is judged by eye: its Done when names screenshots; the job's own entry carries those checks
const shots = (b) => (b.isJob ? b.visualChecks || [] : b.visual ? b.accept || [] : [])
const visualNote = (b) =>
  shots(b).length
    ? ['This batch is judged by eye: save each screenshot named in Done when at that path (a git-ignored repo path or an',
        'absolute temp path), taken after the change from the running app. A shot you could not take goes in the',
        "report's open items, never reported done."].join('\n')
    : ''
// what the plan expects to go wrong, set before the work like Done when
const plan = (b) =>
  (b.risks || []).length
    ? ['Risks (each handled in this batch, or said not to be):', ...b.risks.map((a) => `- ${a}`)].join('\n')
    : ''
// the plan review's findings for one batch: a CONFIRMED one is part of the work, a PLAUSIBLE one is judged
// a finding naming no batch of this plan goes to every batch: it is not lost to a mistyped id
const known = new Set(batches.map((b) => b.id))
const mine = (f, b) => {
  if (b.isJob) return true
  const ids = (f.batches || []).filter((id) => known.has(id))
  return ids.length ? ids.includes(b.id) : true
}
const planFindings = (b) => ((review && review.findings) || []).filter((f) => mine(f, b))
const found = (b) => {
  const fs = planFindings(b)
  return fs.length
    ? ['Plan review found (a CONFIRMED finding is part of this batch and, when not met, goes in `unmet`; judge a PLAUSIBLE one and report the call in choices):',
        ...fs.map((f) => `- ${f.verdict} · ${f.kind} · ${f.what} · ${f.fix}`)].join('\n')
    : ''
}
// what the batch owes beyond Done when, which its reviewer and re-checks check like Done when
const owed = (b) => {
  const items = planFindings(b).filter((f) => f.verdict === 'CONFIRMED').map((f) => `plan review: ${f.what} → ${f.fix}`)
  return items.length ? ['Also owed by this batch (plan review):', ...items.map((i) => `- ${i}`)].join('\n') : ''
}
const commitPrompt = (b) =>
  [`Batch ${b.id}: ${b.title}`, where, '', b.brief, '', done(b), visualNote(b), plan(b), found(b), b.verify ? `Verify: ${b.verify}` : '', job, trailer(b), later(b), report].join('\n')

const scope = (b) => (b.alsoInScope || []).map((s) => `also in scope: ${s} (coordinator)`).join('\n')
// the one review covers the whole job: from the first commit's parent to the last, only the files the job's commits
// touched (other sessions share the checkout and commit in between: shared-checkout.md); set once the plan committed
let base = ''
let jobFiles = []
const jobRange = (hash) =>
  [`\`git diff ${base}..${hash} -- ${jobFiles.map((f) => `':(literal)${f}'`).join(' ') || '.'} ':(exclude)ai/usage'\``,
    `Only this job's commits are in scope (\`git log --format=%h --grep '^Job: ${input.job}$' ${base}..${hash}\`): a hunk`,
    'another job\'s commit made in these files is not reviewed and not fixed.'].join('\n')
const reviewPrompt = (b, hash) =>
  [
    `The user's request: ${input.request || b.title}`,
    `This review covers the whole job ${input.job}: ${batches.map((x) => `${x.id}: ${x.title}`).join('; ')}`,
    where,
    scope(b),
    done(b),
    owed(b),
    shots(b).length
      ? `Visual checks: Read each screenshot these name (the Read tool shows images) and judge it against the check before reading the diff; a missing screenshot, or one that does not show what the check says, is CONFIRMED.\n${shots(b).map((a) => `- ${a}`).join('\n')}`
      : '',
    `Read, not the work tree, and review as one change: ${jobRange(hash)}`,
  ].join('\n')

// a typed title keeps its scope: `feat(x): y` → `fix(x): y`, never `fix: feat(x): y`; a task id stays first:
// `T-12a: y` → `T-12a: fix y`
const fixSubject = (title) => {
  const m = title.match(/^(?:feat|fix|refactor|perf|docs|test|build|ci|chore|style|revert)(\([^)]*\))?!?: (.*)$/)
  if (m) return `fix${m[1] || ''}: ${m[2]}`
  const id = title.match(/^([A-Z][A-Z0-9]*-\d+[a-z]?): (.*)$/)
  return id ? `${id[1]}: fix ${id[2]}` : `fix: ${title}`
}
const list = (fs) => fs.map((f, i) => `${i + 1}. ${f.where} · ${f.what} · ${f.rule} · fix: ${f.fix}`).join('\n')
// the batch's brief and later batches: the fix agent is fresh, and planned work must not read as a blocker
const fixPrompt = (b, hash, fs) =>
  [
    `Review findings on the job ${input.job}, last commit ${hash}. Fix only these, verify the same way and make one`,
    `commit "${fixSubject(b.title)}". The rules were read for the job: read only the rule a finding names.`,
    job,
    where,
    visualNote(b),
    '',
    list(fs),
    '',
    'The brief the commit was made from:',
    b.brief,
    '',
    done(b),
    plan(b),
    found(b),
    later(b),
    b.verify ? `Verify: ${b.verify}` : '',
    report,
  ].join('\n')

const recheckPrompt = (b, hash, fixHash, fs, fresh) =>
  fresh
    ? [
        `The user's request: ${input.request || b.title}`,
        `Job ${input.job}`,
        where,
        scope(b),
        done(b),
        owed(b),
        `A data or rule finding was fixed, so this is a fresh review of the change as a whole: read`,
        jobRange(fixHash),
        'The first review found:',
        list(fs),
      ].join('\n')
    : [
        where,
        `Re-check of a fix. Read only \`git show ${fixHash} -- . ':(exclude)ai/usage'\`. For each finding below, is it`,
        'fixed? Report one still not fixed as CONFIRMED with what is left, and anything new the fix breaks.',
        list(fs),
        done(b),
        owed(b),
      ].join('\n')

const results = {}
const pick = (c, z) => ({
  hash: c.hash, files: c.files, choices: c.choices, owner: c.owner, blockers: c.blockers, unmet: c.unmet || [], notes: c.notes,
  ...(z ? { size: z.size } : {}),
})

// what a fix agent left open (owner decisions, blockers, unmet Done when checks) marks the batch partial, not only its
// fix entry; it holds a later batch that has not started, not a dependent already running (see where a commit lands)
const leftOpen = (r, x) => {
  const owner = (x && x.owner) || []
  const blockers = (x && x.blockers) || []
  const unmet = (x && x.unmet) || []
  r.owner = [...(r.owner || []), ...owner]
  r.blockers.push(...blockers)
  r.unmet = [...(r.unmet || []), ...unmet]
  if (owner.length + blockers.length + unmet.length) r.status = 'partial'
}

async function reviewChain(b, r, need) {
  if (need === 'skip') {
    r.review = 'skipped: move-only or comment-only'
    return
  }
  const rv = await agent(reviewPrompt(b, r.hash), {
    label: `review: [${b.id}] ${b.title}`, phase: 'Review', agentType: 'ai-kit:change-reviewer', schema: REVIEW, ...REV,
  })
  if (!rv || !rv.reviewed) {
    r.review = `not reviewed: ${rv ? rv.checked : 'reviewer failed or was skipped'}`
    return
  }
  const confirmed = rv.findings.filter((f) => f.verdict === 'CONFIRMED')
  r.plausible = rv.findings.filter((f) => f.verdict === 'PLAUSIBLE')
  r.confirmed = confirmed
  if (!confirmed.length) {
    r.review = `no CONFIRMED finding (${rv.checked})`
    return
  }
  // the highest size of the batches the findings fall in, heavy when a fix is about data or a rule; fix2 one tier
  // above; clamped last
  const z1 = sized(confirmed.some((f) => f.dataRule) ? 'heavy' : confirmed.reduce((m, f) => higher(m, b.sizeAt(f.where)), 'light'))
  const z2 = sized(raise(z1.size.planned))
  log(`${b.title}: ${confirmed.length} CONFIRMED → fix${tag(z1)}`)
  const fx = await exclusive(() =>
    agent(fixPrompt(b, r.hash, confirmed), {
      label: `commit: [${b.id} fix] ${b.title}`, phase: 'Fix', agentType: 'ai-kit:committer', schema: COMMIT, ...z1.opts,
    }),
  )
  if (!fx || !fx.hash) {
    r.status = 'partial'
    // the report lists r.confirmed for this review value: no re-check holds the findings
    r.review = 'CONFIRMED findings left unfixed'
    leftOpen(r, fx)
    r.notes.push(...((fx && fx.notes) || []))
    return
  }
  r.fix = pick(fx, z1)
  jobFiles = [...new Set([...jobFiles, ...(fx.files || [])])]
  leftOpen(r, fx)
  const fresh = confirmed.some((f) => f.dataRule)
  const rc = await agent(recheckPrompt(b, r.hash, fx.hash, confirmed, fresh), {
    label: `review: [${b.id} recheck] ${b.title}`, phase: 'Fix', agentType: 'ai-kit:change-reviewer', schema: REVIEW, ...REV,
  })
  if (!(rc && rc.reviewed)) {
    r.recheck = `not re-checked: ${rc ? rc.checked : 'reviewer failed or was skipped'}`
    r.review = 'fixed; not re-checked'
    return
  }
  r.recheck = rc.findings
  r.review = fresh ? 'fixed; fresh review of the data or rule fix' : 'fixed; re-checked once, no third pass'
  let left = (rc.findings || []).filter((f) => f.verdict === 'CONFIRMED')
  // one more fix and a re-check of it, not a stop at the report; an owner decision still open holds it
  if (left.length && !(r.owner || []).length && !r.held) {
    const fx2 = await exclusive(() =>
      agent(fixPrompt(b, fx.hash, left), {
        label: `commit: [${b.id} fix] ${b.title}`, phase: 'Fix', agentType: 'ai-kit:committer', schema: COMMIT, ...z2.opts,
      }),
    )
    // what the fix agent left open counts before its re-check, which may fail
    leftOpen(r, fx2)
    if (fx2 && fx2.hash) {
      r.fix2 = pick(fx2, z2)
      jobFiles = [...new Set([...jobFiles, ...(fx2.files || [])])]
      const fresh2 = left.some((f) => f.dataRule)
      const rc2 = await agent(recheckPrompt(b, `${r.hash} ${fx.hash}`, fx2.hash, left, fresh2), {
        label: `review: [${b.id} recheck] ${b.title}`, phase: 'Fix', agentType: 'ai-kit:change-reviewer', schema: REVIEW, ...REV,
      })
      if (!(rc2 && rc2.reviewed)) {
        r.recheck2 = `not re-checked: ${rc2 ? rc2.checked : 'reviewer failed or was skipped'}`
        r.review = 'fixed; second fix not re-checked'
        r.status = 'partial'
        return
      }
      r.recheck2 = rc2.findings
      left = (rc2.findings || []).filter((f) => f.verdict === 'CONFIRMED')
      r.review = 'fixed; a second fix re-checked'
    } else {
      r.notes.push(...((fx2 && fx2.notes) || []))
    }
  }
  if (left.length) {
    r.status = 'partial'
    r.review = `fixed; ${left.length} CONFIRMED finding(s) left`
    r.blockers.push(`${left.length} CONFIRMED finding(s) left after the last re-check: see ${r.fix2 ? 'recheck2' : 'recheck'}`)
  }
  log(`${b.title}: fix ${(r.fix2 || fx).hash}, ${left.length} CONFIRMED left`)
}

// the plan review runs before any code (docs/plan-batching.md §Plan review): its findings go into the briefs of the
// batches they name; a failed review is noted and the plan runs
const planPrompt = [
  `The user's request: ${input.request || batches[0].title}`,
  where,
  'Plan review: no code is written yet. Read this plan, not a commit, and read the code each batch touches.',
  'Size check: each batch header names its size. heavy fits only code-level difficulty: a migration or data change on live',
  'data; transactions, concurrency or idempotency. Business rules or calculations that a BA report and the brief already',
  'settle stay normal. light fits docs-only, copy, config values, a codemod run, a rename or a move-only change. A size',
  'that does not fit is a PLAUSIBLE finding (kind claim) naming the batch.',
  'Visual batches (header shows visual): a visual batch whose accept only restates the brief\'s mechanism (how it is built) instead of what a person sees, or names no screenshot, is a CONFIRMED finding (kind claim).',
  'File size: a batch that edits a code file over 40,000 characters at HEAD (not bytes: `git cat-file -s HEAD:<path>` at most 40000 is under it; above that, `git show HEAD:<path> | wc -m` in a UTF-8 locale) without a move-only split',
  'planned before it is a CONFIRMED finding (kind claim): the pre-commit refuses such an edit (conventions/general.md item 12).',
  ...batches.flatMap((b) => [
    '', `Batch ${b.id} (size ${sizeOf(b.size)}${b.visual ? ', visual' : ''}): ${b.title}${(b.waitsFor || []).length ? ` (waits for ${b.waitsFor.join(', ')})` : ''}`,
    b.brief, done(b), plan(b), scope(b),
  ]),
].join('\n')
let review = null
try {
  if (batches.length > 1) review = await agent(planPrompt, { label: 'review: plan', phase: 'Plan review', agentType: 'ai-kit:change-reviewer', schema: PLAN_REVIEW, ...REV })
} catch (e) {
  log(`plan review failed: ${e && e.message}`)
}
const planReview = review && review.reviewed ? review : null
if (!planReview) review = null
log(`plan review: ${planReview ? `${planReview.findings.length} finding(s)` : 'not done'}`)

const needs = {}
for (const [i, b] of batches.entries()) {
  const head = { id: b.id, title: b.title }
  const waiting = (b.waitsFor || []).filter((w) => !results[w] || results[w].status !== 'committed')
  if (waiting.length) {
    results[b.id] = { ...head, status: 'skipped', reason: `waits for ${waiting.join(', ')}, not committed in full` }
    log(`${i + 1}/${batches.length} ${b.title}: skipped, waits for ${waiting.join(', ')}`)
    continue
  }
  const z = sized(b.size)
  if (z.size.ran !== 'normal') log(`${i + 1}/${batches.length} ${b.title}: runs at ${z.size.ran}`)
  const c = await exclusive(() =>
    agent(commitPrompt(b), {
      label: `commit: [${b.id}] ${b.title}`, phase: 'Commit', agentType: 'ai-kit:committer', schema: COMMIT, ...z.opts,
    }),
  )
  if (!c || !c.hash) {
    results[b.id] = {
      ...head, size: z.size, status: 'blocked', owner: (c && c.owner) || [],
      blockers: (c && c.blockers) || ['agent failed'], notes: (c && c.notes) || [],
    }
    log(`${i + 1}/${batches.length} ${b.title}: not committed`)
    continue
  }
  // an owner decision, a blocker or an unmet Done when check left open: the commit stands, but no batch that waits on
  // it runs; notes never hold one
  const held = c.owner.length || c.blockers.length || (c.unmet || []).length
  const r = { ...head, status: held ? 'partial' : 'committed', ...pick(c, z) }
  results[b.id] = r
  log(`${i + 1}/${batches.length} ${b.title} → ${c.hash}${held ? ' (left open: see report)' : ''}`)
  needs[b.id] = c.review
}

// highest size over the files a finding names: the batches whose commit holds the file, else a batch whose brief names
// it, else normal; never the job's heaviest batch for that alone
const findingSize = (where, list, res) => {
  const esc = (t) => t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
  const sizes = (bs) => bs.reduce((m, x) => higher(m, x.size), 'light')
  const one = (file) => {
    const same = (p) => p === file || p.endsWith(`/${file}`) || file.endsWith(`/${p}`)
    const built = list.filter((x) => res[x.id] && res[x.id].hash && (res[x.id].files || []).some(same))
    if (built.length) return sizes(built)
    const named = new RegExp(`(^|[\\s/\`'"(])${esc(file)}($|[\\s\`'"),:;.])`)
    const unbuilt = list.filter((x) => !(res[x.id] && res[x.id].hash) && named.test(String(x.brief || '')))
    return unbuilt.length ? sizes(unbuilt) : 'normal'
  }
  const files = String(where || '').split(/[,;]/).map((t) => /^\s*(?:\.\/)?([^\s:,;()]+)/.exec(t)?.[1]).filter(Boolean)
  return files.length ? files.reduce((m, f) => higher(m, one(f)), 'light') : 'normal'
}

// one review of the whole job, after its last commit: the plan's checks and risks together
const made = batches.map((b) => results[b.id]).filter((r) => r && r.hash)
let jobReview = null
if (made.length) {
  base = `${made[0].hash}^`
  jobFiles = [...new Set(made.flatMap((r) => r.files || []))]
  const jb = {
    id: 'job', isJob: true, title: `review findings of ${input.job}`, brief: batches.map((b) => `${b.id}: ${b.title}\n${b.brief}`).join('\n\n'),
    accept: batches.flatMap((b) => b.accept || []),
    visualChecks: batches.filter((b) => b.visual).flatMap((b) => b.accept || []),
    risks: batches.flatMap((b) => b.risks || []), verify: [...new Set(batches.map((b) => b.verify).filter(Boolean))].join(' && '),
    alsoInScope: batches.flatMap((b) => b.alsoInScope || []),
    sizeAt: (where) => findingSize(where, batches, results),
  }
  jobReview = { id: 'job', title: jb.title, status: 'committed', hash: made.at(-1).hash, owner: [], blockers: [], unmet: [], notes: [],
    held: made.some((r) => (r.owner || []).length) }
  const need = made.every((r) => needs[r.id] === 'skip') ? 'skip' : 'review'
  await reviewChain(jb, jobReview, need).catch((e) => {
    jobReview.status = 'partial'
    jobReview.review = `review chain failed: ${e && e.message}`
  })
}
return {
  planReview: batches.length < 2 ? 'skipped: one batch' : planReview ? { findings: planReview.findings, checked: planReview.checked } : 'not reviewed',
  batches: batches.map((b) => results[b.id]),
  review: jobReview,
}
