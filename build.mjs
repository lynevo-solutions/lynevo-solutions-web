// Build for Vercel: copies the site to dist/ with
//  1. content-hashed names for everything under media/ and fonts/, so those
//     files can be cached for a year (vercel.json) and a changed file is a new URL;
//  2. local stylesheets (<link rel="stylesheet" href="/fonts/fonts.css">) inlined
//     into the page, so no stylesheet request blocks the first render;
//  3. minified inline CSS, JS and JSON-LD, and HTML without comments or indentation.
// The source files stay readable and are what you edit. Run: npm run build
import { createHash } from 'node:crypto';
import { promises as fs } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { transform } from 'esbuild';

const ROOT = path.dirname(fileURLToPath(import.meta.url));
const OUT = path.join(ROOT, 'dist');
const SKIP = new Set(['dist', 'node_modules', 'tools', '.git', '.vercel', '.gitignore', '.DS_Store',
  'build.mjs', 'package.json', 'package-lock.json', 'vercel.json', 'README.md']);
const HASHED_DIRS = ['media', 'fonts'];
const HASHED_EXT = new Set(['.mp4', '.webm', '.avif', '.webp', '.jpg', '.jpeg', '.png', '.woff2', '.css']);

async function walk(dir, rel = '') {
  const out = [];
  for (const e of await fs.readdir(path.join(dir, rel), { withFileTypes: true })) {
    if (!rel && SKIP.has(e.name)) continue;
    if (e.name === '.DS_Store') continue;
    const r = rel ? `${rel}/${e.name}` : e.name;
    if (e.isDirectory()) out.push(...(await walk(dir, r)));
    else out.push(r);
  }
  return out;
}

const hashName = (rel, buf) => {
  const h = createHash('sha256').update(buf).digest('hex').slice(0, 10);
  const ext = path.extname(rel);
  return `${rel.slice(0, -ext.length)}.${h}${ext}`;
};
const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

// Replace every "/media/x.ext" or "/fonts/x.ext" reference with its hashed name.
function rewriteRefs(text, map) {
  const keys = Object.keys(map).sort((a, b) => b.length - a.length);
  if (!keys.length) return text;
  const re = new RegExp(`(${keys.map(esc).join('|')})(?![\\w.-])`, 'g');
  return text.replace(re, (m) => map[m]);
}

async function minifyHtml(html) {
  const parts = [];
  // Pull out <style>/<script> bodies first so the whitespace pass never touches them
  html = html.replace(/<(style|script)(\b[^>]*)>([\s\S]*?)<\/\1>/gi, (m, tag, attrs, body) => {
    parts.push({ tag: tag.toLowerCase(), attrs, body });
    return `\u0000${parts.length - 1}\u0000`;
  });
  html = html
    .replace(/<!--(?!\[if)[\s\S]*?-->/g, '')
    .replace(/[ \t]*\n[\s]*/g, '\n')
    .replace(/[ \t]{2,}/g, ' ')
    .trim();
  for (let i = 0; i < parts.length; i++) {
    const { tag, attrs, body } = parts[i];
    let min = body;
    if (tag === 'style') {
      min = (await transform(body, { loader: 'css', minify: true })).code.trim();
    } else if (/type=["']application\/ld\+json["']/i.test(attrs)) {
      min = JSON.stringify(JSON.parse(body));
    } else if (!/type=/i.test(attrs) || /type=["'](text|application)\/javascript["']/i.test(attrs)) {
      min = (await transform(body, { loader: 'js', minify: true, legalComments: 'none' })).code.trim();
    }
    html = html.replace(`\u0000${i}\u0000`, () => `<${tag}${attrs}>${min}</${tag}>`);
  }
  return html + '\n';
}

async function main() {
  await fs.rm(OUT, { recursive: true, force: true });
  const files = await walk(ROOT);
  const map = {};
  const write = async (rel, data) => {
    await fs.mkdir(path.dirname(path.join(OUT, rel)), { recursive: true });
    await fs.writeFile(path.join(OUT, rel), data);
  };

  // 1. hashed binaries (fonts, video, images)
  const hashed = files.filter((f) => HASHED_DIRS.includes(f.split('/')[0]) && HASHED_EXT.has(path.extname(f)));
  for (const rel of hashed.filter((f) => !f.endsWith('.css'))) {
    const buf = await fs.readFile(path.join(ROOT, rel));
    const out = hashName(rel, buf);
    map[`/${rel}`] = `/${out}`;
    await write(out, buf);
  }
  // 2. stylesheets in hashed dirs: rewrite their font URLs, minify, then hash
  for (const rel of hashed.filter((f) => f.endsWith('.css'))) {
    const css = rewriteRefs(await fs.readFile(path.join(ROOT, rel), 'utf8'), map);
    const min = (await transform(css, { loader: 'css', minify: true })).code;
    const out = hashName(rel, Buffer.from(min));
    map[`/${rel}`] = `/${out}`;
    await write(out, min);
  }
  // 3. pages and everything else
  for (const rel of files.filter((f) => !hashed.includes(f))) {
    if (rel.endsWith('.html')) {
      let html = await fs.readFile(path.join(ROOT, rel), 'utf8');
      const links = [...html.matchAll(/<link rel="stylesheet" href="(\/[^"]+\.css)">\n?/g)];
      for (const [tag, href] of links) {
        const css = await fs.readFile(path.join(ROOT, href), 'utf8');
        html = html.replace(tag, () => `<style>\n${css}\n</style>\n`);
      }
      html = rewriteRefs(html, map);
      await write(rel, await minifyHtml(html));
    } else {
      await write(rel, await fs.readFile(path.join(ROOT, rel)));
    }
  }

  // 4. every /media/ and /fonts/ reference in the output must exist
  const missing = [];
  for (const rel of await walk(OUT)) {
    if (!/\.(html|css)$/.test(rel)) continue;
    const text = await fs.readFile(path.join(OUT, rel), 'utf8');
    for (const [, ref] of text.matchAll(/(?:https:\/\/www\.lynevo\.fi)?(\/(?:media|fonts)\/[\w./-]+)/g)) {
      try { await fs.access(path.join(OUT, ref)); } catch { missing.push(`${rel}: ${ref}`); }
    }
  }
  if (missing.length) {
    console.error('Missing assets referenced in the build:\n  ' + missing.join('\n  '));
    process.exit(1);
  }
  console.log(`built ${files.length} files into dist/ (${Object.keys(map).length} hashed)`);
}

main().catch((e) => { console.error(e); process.exit(1); });
