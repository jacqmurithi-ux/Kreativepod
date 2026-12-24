#!/usr/bin/env node
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join } from 'node:path';

const root = 'dist';
const htmlPath = join(root, 'index.html');
let html;
try { html = readFileSync(htmlPath, 'utf8'); }
catch { throw new Error('dist/index.html is missing; production build did not emit the Pages entry point.'); }

if (html.includes('/src/main.tsx') || html.includes('src/main.tsx')) {
  throw new Error('Built HTML still references the TypeScript development entry point.');
}

const refs = [...html.matchAll(/(?:src|href)="([^"]+\.(?:js|css)(?:\\?[^"]*)?)"/g)].map(m => m[1]);
if (refs.length < 2) throw new Error('Expected compiled JavaScript and CSS references in dist/index.html.');

for (const ref of refs) {
  if (!ref.startsWith('/Kreativepod/assets/')) {
    throw new Error(`Asset URL is not rooted at the GitHub Pages project path: ${ref}`);
  }
  const relative = ref.replace(/^\\//, '');
  const full = join(root, relative.replace(/^Kreativepod\\//, ''));
  if (!statSync(full, { throwIfNoEntry: false })?.isFile()) {
    throw new Error(`Referenced build asset is missing: ${full}`);
  }
}

const assets = readdirSync(join(root, 'assets'));
if (!assets.some(name => name.endsWith('.js')) || !assets.some(name => name.endsWith('.css'))) {
  throw new Error('dist/assets must contain at least one compiled .js and .css file.');
}
console.log(`PASS: ${htmlPath} references ${refs.length} existing compiled assets under /Kreativepod/assets/.`);
console.log('PASS: no development TypeScript entry point is referenced.');
