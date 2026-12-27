import assert from 'node:assert/strict'
import test from 'node:test'
import { readFileSync } from 'node:fs'
import { createContext, runInContext } from 'node:vm'

const runtime = createContext({})
for (const name of ['vendor.js', 'answer.js']) {
  runInContext(readFileSync('../../apps/Answer/' + name, 'utf8'), runtime, {filename: name})
}
const render = runInContext('s => md.render(s)', runtime)
test('mixed Markdown and the handwritten difference of squares', () => {
  const html = render(String.raw`What I read is \((x+y)(x-y)\).

### Why it works
\[
(x+y)(x-y)=x(x-y)+y(x-y)
\]
Now **distribute**:
\[
= x^2-xy+xy-y^2
\]

1. Cancel terms.
2. Result: $x^2-y^2$`)
  assert.equal((html.match(/class="formula"/g) || []).length, 2)
  assert.equal((html.match(/class="inline-math"/g) || []).length, 2)
  for (const part of ['<h3>', '<ol>', '<strong>', '<msup>']) assert.ok(html.includes(part), part)
})
test('fractions, roots, multiline alignment and protected code', () => {
  const html = render('$$\\frac{1}{\\sqrt{x}}$$\n\n`$raw$`\n\n```math\n\\begin{aligned}x&=1\\\\y&=2\\end{aligned}\n```')
  for (const part of ['<mfrac>', '<msqrt>', '<mtable', '<code>$raw$</code>']) assert.ok(html.includes(part), part)
  assert.match(render('Costs $5 and $10.'), /Costs \$5 and \$10/)
})
test('inert markup, no remote resources, local fallback', () => {
  const html = render(String.raw`<script>bad()</script> [link](https://example.org) ![img](https://example.org/1) $\includegraphics{https://example.org/2}$ $\unknown{x}$`)
  assert.doesNotMatch(html, /<(script|img|a)\b|src=|href=/)
  assert.match(html, /math-source/)
  assert.match(html, /&lt;script&gt;/)
})
test('only rendered math becomes a formula choice, in order and without duplicates', () => {
  const choices = runInContext('s => { const env = { formulas: new Set() }; md.render(s, env); return Array.from(env.formulas) }', runtime)
  const input = 'Use $x$ and \\[x^2\\] then $x$. `$code$` $\\unknown{x}$ $\\href{a}{b}$\n\n```latex\ny=3\n```'
  assert.deepEqual([...choices(input)], ['x', 'x^2', 'y=3'])
})
