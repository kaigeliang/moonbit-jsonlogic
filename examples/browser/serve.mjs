import http from 'node:http';
import {readFile} from 'node:fs/promises';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
const root = fileURLToPath(new URL('../../', import.meta.url));
const port = Number(process.env.PORT ?? 4175);
const types = {'.html': 'text/html; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8', '.json': 'application/json', '.wasm': 'application/wasm',
  '.css': 'text/css', '.woff': 'font/woff', '.woff2': 'font/woff2'};
http.createServer(async (request, response) => {
  try {
    const url = new URL(request.url, 'http://localhost');
    const requested = url.pathname === '/' ? '/examples/browser/index.html' : decodeURIComponent(url.pathname);
    const filename = path.resolve(root, `.${requested}`);
    const allowed = ['examples/browser/', 'sdk/', 'output/sdk/', 'output/browser/', 'node_modules/@formio/js/dist/'];
    const relative = path.relative(root, filename).replaceAll(path.sep, '/');
    if (!allowed.some(prefix => relative.startsWith(prefix))) { response.writeHead(403); return response.end('Forbidden'); }
    const content = await readFile(filename);
    response.writeHead(200, {'Content-Type': types[path.extname(filename)] ?? 'application/octet-stream',
      'Cache-Control': 'no-store'});
    response.end(content);
  } catch { response.writeHead(404); response.end('Not found'); }
}).listen(port, '127.0.0.1', () => console.log(`Browser demo: http://127.0.0.1:${port}/`));
