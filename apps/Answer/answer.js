'use strict'

// Parse delimited math before Markdown turns backslashes into escapes. Code
// spans and fenced blocks are already opaque to the inline tokenizer.
const md = markdownit({ html: false, linkify: false, typographer: false })
const escape = md.utils.escapeHtml
md.renderer.rules.link_open = md.renderer.rules.link_close = () => ''
md.renderer.rules.image = (tokens, i) => escape(tokens[i].content)

function math(tex, display, env) {
  const source = tex.trim()
  try {
    const html = katex.renderToString(source, {
      displayMode: display, throwOnError: true, trust: false, strict: 'ignore',
      maxSize: 10, maxExpand: 400
    })
    if (env?.formulas && source && !/\\(?:href|url|includegraphics|html\w+|class|style|require|def|gdef|newcommand)\b/i.test(source)) {
      env.formulas.add(source)
    }
    return '<span class="' + (display ? 'formula' : 'inline-math') + '">' + html + '</span>'
  } catch {
    return '<code class="math-source">' + escape(source) + '</code>'
  }
}

const pairs = [['\\[', '\\]', true], ['\\(', '\\)', false], ['$$', '$$', true], ['$', '$', false]]
md.inline.ruler.before('escape', 'math', (state, silent) => {
  const { src, pos, posMax } = state
  if (src[pos] !== '$' && src[pos] !== '\\') return false
  const pair = pairs.find(([open]) => src.startsWith(open, pos))
  if (!pair) return false
  const [open, close, display] = pair
  const start = pos + open.length
  if (open === '$' && /\s/.test(src[start])) return false
  for (let end = start; end < posMax; end++) {
    if (src.startsWith(close, end)) {
      if (end === start || end + close.length > posMax) return false
      if (open === '$' && (/\s/.test(src[end - 1]) || /\d/.test(src[end + 1]))) return false
      if (!silent) {
        const token = state.push('math', '', 0)
        token.content = src.slice(start, end)
        token.block = display
      }
      state.pos = end + close.length
      return true
    }
    if (src[end] === '\\') end++
  }
  return false
})
md.renderer.rules.math = (tokens, i, options, env) => math(tokens[i].content, tokens[i].block, env)
const fence = md.renderer.rules.fence
md.renderer.rules.fence = (tokens, i, ...rest) => {
  if (/^(math|latex|tex)$/i.test(tokens[i].info.trim())) return math(tokens[i].content, true, rest[1])
  return fence(tokens, i, ...rest)
}

function renderAnswer(source, size, formula, compact) {
  document.documentElement.style.fontSize = size + 'px'
  const target = document.getElementById('answer')
  target.classList.toggle('compact', compact)
  const env = { formulas: new Set() }
  target.innerHTML = formula ? math(source, true, env) : md.render(source, env)
  if (!target.textContent.trim()) target.textContent = source
  return Array.from(env.formulas)
}
