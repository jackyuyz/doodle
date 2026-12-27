import { readFileSync, readdirSync, writeFileSync } from 'node:fs'

const read = path => readFileSync('node_modules/' + path, 'utf8')
const save = (file, text) => writeFileSync('../../apps/Answer/' + file, text.trimEnd() + '\n')
const js = ['markdown-it/dist/browser/markdown-it.umd.min.js', 'katex/dist/katex.min.js']
save('vendor.js', js.map(path => read(path).replace(/^\/\/# sourceMappingURL=.*$/gm, '').trim()).join(';\n'))

// Keep the WOFF2 faces locally, without needing a build script in Xcode.
const styles = read('katex/dist/katex.min.css').replace(/src:url\((fonts\/[^)]+\.woff2)\)[^}]+/g, (_, path) => {
  const bytes = readFileSync('node_modules/katex/dist/' + path)
  return 'src:url(data:font/woff2;base64,' + bytes.toString('base64') + ') format("woff2")'
})
if (styles.includes('url(fonts/') || !styles.includes('data:font/woff2')) throw Error('Unexpected font CSS')
save('katex.css', styles)
const packages = ['katex', 'markdown-it', 'entities', 'linkify-it', 'mdurl', 'punycode.js', 'uc.micro']
save('Notices.txt', packages.map(name => {
  const license = readdirSync('node_modules/' + name).find(file => file.startsWith('LICENSE'))
  return name + ' ' + JSON.parse(read(name + '/package.json')).version + '\n' +
    read(name + '/' + license).trim().replace(/[ \t]+$/gm, '')
}).join('\n\n'))
