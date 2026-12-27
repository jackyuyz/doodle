'use strict'

// Parse delimited math before Markdown turns backslashes into escapes. Code
// spans and fenced blocks are already opaque to the inline tokenizer.
const md = markdownit({ html: false, linkify: false, typographer: false })
const escape = md.utils.escapeHtml
md.renderer.rules.link_open = md.renderer.rules.link_close = () => ''
md.renderer.rules.image = (tokens, i) => escape(tokens[i].content)

function math(tex, display) {
  const source = tex.trim()
  try {
    const html = katex.renderToString(source, {
      displayMode: display, throwOnError: true, trust: false, strict: 'ignore',
      maxSize: 10, maxExpand: 400
    })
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
md.renderer.rules.math = (tokens, i) => math(tokens[i].content, tokens[i].block)
const fence = md.renderer.rules.fence
md.renderer.rules.fence = (tokens, i, ...rest) => {
  if (/^(math|latex|tex)$/i.test(tokens[i].info.trim())) return math(tokens[i].content, true)
  return fence(tokens, i, ...rest)
}

function renderAnswer(source, size) {
  document.documentElement.style.fontSize = size + 'px'
  const target = document.getElementById('answer')
  target.innerHTML = md.render(source)
  if (!target.textContent.trim()) target.textContent = source
}
